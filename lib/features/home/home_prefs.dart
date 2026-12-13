// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';

/// The cards Home and a space's overview can show, in their default order.
enum HomeCard {
  live('Live now', 'Calls running in your rooms', Icons.graphic_eq),
  forYou('For you', 'Replies, mentions and reactions', Icons.alternate_email),
  invites(
    'Invites',
    'Rooms and spaces you are invited to',
    Icons.mail_outline,
    inSpace: false,
  ),
  following(
    'From people you follow',
    'New messages from people you follow',
    Icons.people_outline,
  ),
  unread('Unread', 'Unread rooms, grouped by space', Icons.grid_view_rounded),
  rooms(
    'Rooms',
    'Everything in this space, joined or not',
    Icons.tag,
    onHome: false,
  );

  const HomeCard(
    this.title,
    this.description,
    this.icon, {
    this.onHome = true,
    this.inSpace = true,
  });

  final String title;
  final String description;
  final IconData icon;

  /// Whether Home offers it.
  final bool onHome;

  /// Whether a space's overview offers it.
  final bool inSpace;

  /// What it says in the card gallery of a space, where everything is about
  /// that space.
  String describe({required bool space}) => switch (this) {
    unread when space => 'Unread rooms in this space',
    live when space => 'Calls running in this space',
    _ => description,
  };
}

/// The cards Home offers, in their default order.
final homeCards = [
  for (final card in HomeCard.values)
    if (card.onHome) card,
];

/// The cards a space's overview offers, in their default order: its rooms
/// before what comes from people you follow, because they are what the
/// overview used to be.
final spaceCards = [
  HomeCard.live,
  HomeCard.forYou,
  HomeCard.unread,
  HomeCard.rooms,
  HomeCard.following,
];

/// Which cards show, and in which order.
@immutable
class HomeLayout {
  const HomeLayout({required this.order, required this.hidden});

  /// Every card of [all] shown, in that order.
  HomeLayout.standardOf(List<HomeCard> all)
    : order = List.unmodifiable(all),
      hidden = const {};

  static final standard = HomeLayout.standardOf(homeCards);

  /// Every card, shown or not.
  final List<HomeCard> order;
  final Set<HomeCard> hidden;

  List<HomeCard> get visible => [
    for (final card in order)
      if (!hidden.contains(card)) card,
  ];

  @override
  bool operator ==(Object other) =>
      other is HomeLayout &&
      listEquals(order, other.order) &&
      setEquals(hidden, other.hidden);

  @override
  int get hashCode => Object.hash(Object.hashAll(order), hidden.length);
}

/// Home's cards, or the cards of every space's overview, per computer.
class HomeLayoutPrefs extends Notifier<HomeLayout> {
  HomeLayoutPrefs(this._key, this.all);

  final String _key;

  /// The cards on offer, in their default order.
  final List<HomeCard> all;

  bool get isStandard => listEquals(state.order, all) && state.hidden.isEmpty;

  @override
  HomeLayout build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw == null) return HomeLayout.standardOf(all);
    try {
      final json = (jsonDecode(raw) as Map).cast<String, Object?>();
      HomeCard? byName(Object? name) =>
          all.where((c) => c.name == name).firstOrNull;
      final order = <HomeCard>[
        for (final name in (json['order'] as List? ?? const [])) ?byName(name),
      ];
      // Cards added in a later version go to the end, shown.
      for (final card in all) {
        if (!order.contains(card)) order.add(card);
      }
      return HomeLayout(
        order: List.unmodifiable(order.toSet()),
        hidden: {
          for (final name in (json['hidden'] as List? ?? const []))
            ?byName(name),
        },
      );
    } on FormatException {
      return HomeLayout.standardOf(all);
    } on TypeError {
      return HomeLayout.standardOf(all);
    }
  }

  void _set(HomeLayout layout) {
    state = layout;
    ref
        .read(prefsProvider)
        .setString(
          _key,
          jsonEncode({
            'order': [for (final c in layout.order) c.name],
            'hidden': [for (final c in layout.hidden) c.name],
          }),
        );
  }

  /// Moves the shown card at [from] to [to], both indexes into the shown
  /// cards. Hidden cards keep their place at the end.
  void move(int from, int to) {
    final visible = [...state.visible];
    final card = visible.removeAt(from);
    visible.insert(to.clamp(0, visible.length), card);
    _set(
      HomeLayout(
        order: [
          ...visible,
          for (final c in state.order)
            if (state.hidden.contains(c)) c,
        ],
        hidden: state.hidden,
      ),
    );
  }

  void hide(HomeCard card) =>
      _set(HomeLayout(order: state.order, hidden: {...state.hidden, card}));

  /// Shows [card] again, at the end of the shown cards.
  void add(HomeCard card) => _set(
    HomeLayout(
      order: [...state.order.where((c) => c != card), card],
      hidden: {...state.hidden}..remove(card),
    ),
  );

  void reset() => _set(HomeLayout.standardOf(all));
}

final homeLayoutProvider = NotifierProvider<HomeLayoutPrefs, HomeLayout>(
  () => HomeLayoutPrefs('home_cards_v1', homeCards),
);

/// One layout for every space's overview: what a space shows is the same
/// kind of thing in each.
final spaceLayoutProvider = NotifierProvider<HomeLayoutPrefs, HomeLayout>(
  () => HomeLayoutPrefs('space_cards_v1', spaceCards),
);

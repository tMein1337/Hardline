// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/injected_providers.dart';

/// The cards Home can show, in their default order.
enum HomeCard {
  live('Live now', 'Calls running in your rooms', Icons.graphic_eq),
  forYou('For you', 'Replies, mentions and reactions', Icons.alternate_email),
  invites('Invites', 'Rooms and spaces you are invited to', Icons.mail_outline),
  following(
    'From people you follow',
    'New messages from people you follow',
    Icons.people_outline,
  ),
  unread('Unread', 'Unread rooms, grouped by space', Icons.grid_view_rounded);

  const HomeCard(this.title, this.description, this.icon);

  final String title;
  final String description;
  final IconData icon;
}

/// Which Home cards show, and in which order.
@immutable
class HomeLayout {
  const HomeLayout({required this.order, required this.hidden});

  static final standard = HomeLayout(
    order: List.unmodifiable(HomeCard.values),
    hidden: const {},
  );

  /// Every card, shown or not.
  final List<HomeCard> order;
  final Set<HomeCard> hidden;

  List<HomeCard> get visible => [
    for (final card in order)
      if (!hidden.contains(card)) card,
  ];

  bool get isStandard => listEquals(order, HomeCard.values) && hidden.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is HomeLayout &&
      listEquals(order, other.order) &&
      setEquals(hidden, other.hidden);

  @override
  int get hashCode => Object.hash(Object.hashAll(order), hidden.length);
}

/// Home's cards, per computer.
class HomeLayoutPrefs extends Notifier<HomeLayout> {
  static const _key = 'home_cards_v1';

  @override
  HomeLayout build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw == null) return HomeLayout.standard;
    try {
      final json = (jsonDecode(raw) as Map).cast<String, Object?>();
      HomeCard? byName(Object? name) =>
          HomeCard.values.where((c) => c.name == name).firstOrNull;
      final order = <HomeCard>[
        for (final name in (json['order'] as List? ?? const [])) ?byName(name),
      ];
      // Cards added in a later version go to the end, shown.
      for (final card in HomeCard.values) {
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
      return HomeLayout.standard;
    } on TypeError {
      return HomeLayout.standard;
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

  void reset() => _set(HomeLayout.standard);
}

final homeLayoutProvider = NotifierProvider<HomeLayoutPrefs, HomeLayout>(
  HomeLayoutPrefs.new,
);

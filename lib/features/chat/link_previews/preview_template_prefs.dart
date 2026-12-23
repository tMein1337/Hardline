// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/injected_providers.dart';
import 'builtin_templates.dart';
import 'preview_templates.dart';

/// Every template in priority order, and which are switched off.
@immutable
class PreviewTemplates {
  const PreviewTemplates({required this.all, this.disabled = const {}});

  final List<PreviewTemplate> all;
  final Set<String> disabled;

  List<PreviewTemplate> get enabled => [
    for (final t in all)
      if (!disabled.contains(t.id)) t,
  ];

  /// Imported templates that collide; the higher one is used.
  Set<String> get conflicts => templateConflicts(enabled);

  bool isEnabled(String id) => !disabled.contains(id);
}

final List<PreviewTemplate> _builtIns = [
  for (final MapEntry(:key, :value) in builtInTemplateSources.entries)
    PreviewTemplate.parse(value, id: key, builtIn: true),
];

/// Whether [entry], one of the imported ones as stored, can be read.
bool isPreviewTemplate(Object? entry) {
  if (entry case {'id': final String id, 'text': final String text}) {
    try {
      PreviewTemplate.parse(text, id: id);
      return true;
    } on PreviewTemplateException {
      return false;
    }
  }
  return false;
}

class PreviewTemplatesController extends Notifier<PreviewTemplates> {
  static const _key = 'preview_templates_v1';

  @override
  PreviewTemplates build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    Object? json;
    try {
      json = raw == null ? null : jsonDecode(raw);
    } catch (_) {}
    if (json is! Map) return PreviewTemplates(all: _builtIns);

    final byId = {for (final t in _builtIns) t.id: t};
    final imported = json['imported'];
    if (imported is List) {
      for (final entry in imported) {
        if (entry is! Map) continue;
        final id = entry['id'];
        final text = entry['text'];
        if (id is! String || text is! String || byId.containsKey(id)) continue;
        try {
          byId[id] = PreviewTemplate.parse(text, id: id);
        } on PreviewTemplateException catch (error) {
          debugPrint('Skipping preview template $id: $error');
        }
      }
    }
    final ordered = <PreviewTemplate>[];
    final order = json['order'];
    if (order is List) {
      for (final id in order) {
        if (byId.remove(id) case final t?) ordered.add(t);
      }
    }
    // New ones (and built-ins added since) at the end.
    ordered.addAll(byId.values);
    final disabled = json['disabled'];
    return PreviewTemplates(
      all: ordered,
      disabled: {
        if (disabled is List)
          for (final id in disabled)
            if (id is String) id,
      },
    );
  }

  void _save(PreviewTemplates next) {
    state = next;
    unawaited(
      ref
          .read(prefsProvider)
          .setString(
            _key,
            jsonEncode({
              'order': [for (final t in next.all) t.id],
              'disabled': next.disabled.toList(),
              'imported': [
                for (final t in next.all)
                  if (!t.builtIn) {'id': t.id, 'text': t.source},
              ],
            }),
          ),
    );
  }

  String _newId() {
    final taken = {for (final t in state.all) t.id};
    var n = DateTime.now().microsecondsSinceEpoch;
    while (taken.contains('imported-$n')) {
      n++;
    }
    return 'imported-$n';
  }

  /// Adds a template from a file's text, at the top. Throws
  /// [PreviewTemplateException] when it is not one.
  PreviewTemplate import(String text) {
    final template = PreviewTemplate.parse(text, id: _newId());
    _save(
      PreviewTemplates(all: [template, ...state.all], disabled: state.disabled),
    );
    return template;
  }

  /// An editable copy, right above the original.
  void duplicate(String id) {
    final index = state.all.indexWhere((t) => t.id == id);
    if (index < 0) return;
    final original = state.all[index];
    final json = jsonDecode(original.source) as Map<String, Object?>;
    json['name'] = '${original.name} copy';
    final copy = PreviewTemplate.parse(
      const JsonEncoder.withIndent('  ').convert(json),
      id: _newId(),
    );
    _save(
      PreviewTemplates(
        all: [...state.all]..insert(index, copy),
        disabled: state.disabled,
      ),
    );
  }

  /// Imported ones only: built-ins can be switched off.
  void remove(String id) {
    if (state.all.any((t) => t.id == id && t.builtIn)) return;
    _save(
      PreviewTemplates(
        all: [
          for (final t in state.all)
            if (t.id != id) t,
        ],
        disabled: {...state.disabled}..remove(id),
      ),
    );
  }

  void setEnabled(String id, bool enabled) => _save(
    PreviewTemplates(
      all: state.all,
      disabled: enabled
          ? ({...state.disabled}..remove(id))
          : {...state.disabled, id},
    ),
  );

  void move(String id, int delta) {
    final all = [...state.all];
    final from = all.indexWhere((t) => t.id == id);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= all.length) return;
    all.insert(to, all.removeAt(from));
    _save(PreviewTemplates(all: all, disabled: state.disabled));
  }
}

final previewTemplatesProvider =
    NotifierProvider<PreviewTemplatesController, PreviewTemplates>(
      PreviewTemplatesController.new,
    );

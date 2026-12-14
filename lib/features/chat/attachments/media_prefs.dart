// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:matrix/matrix.dart';

import '../../../core/providers/injected_providers.dart';

const _prefsKey = 'media_prefs_v1';

/// The largest "load automatically" limit the setting offers, in MB.
const kMaxAutoLoadMb = 100;

/// Settings › Chat › Media and files: whether pictures, videos and text
/// files show a preview in the timeline, and how large a file may be for it
/// to load on its own. The floating layouts only; legacy keeps its rules.
@immutable
class MediaPrefs {
  const MediaPrefs({this.filePreviews = true, this.autoLoadMb = 10});

  factory MediaPrefs.fromJson(Map<String, Object?> json) {
    final previews = json['filePreviews'];
    final limit = json['autoLoadMb'];
    return MediaPrefs(
      filePreviews: previews is bool ? previews : true,
      autoLoadMb: limit is int ? limit.clamp(0, kMaxAutoLoadMb) : 10,
    );
  }

  final bool filePreviews;

  /// 0: nothing loads on its own.
  final int autoLoadMb;

  int get autoLoadBytes => autoLoadMb * 1024 * 1024;

  MediaPrefs copyWith({bool? filePreviews, int? autoLoadMb}) => MediaPrefs(
    filePreviews: filePreviews ?? this.filePreviews,
    autoLoadMb: autoLoadMb ?? this.autoLoadMb,
  );

  Map<String, Object?> toJson() => {
    'filePreviews': filePreviews,
    'autoLoadMb': autoLoadMb,
  };

  /// Whether [event]'s preview may load without a click: previews are on and
  /// what the preview fetches (the thumbnail when there is one, else the
  /// file) is within the limit. A size the sender did not give counts as
  /// small, as the timeline always has.
  bool loadsOnItsOwn(Event event) {
    if (!filePreviews || autoLoadMb == 0) return false;
    final thumbnail = event.hasThumbnail
        ? event.thumbnailInfoMap.tryGet<int>('size')
        : null;
    final size = event.hasThumbnail
        ? thumbnail
        : event.infoMap.tryGet<int>('size');
    return size == null || size <= autoLoadBytes;
  }

  @override
  bool operator ==(Object other) =>
      other is MediaPrefs &&
      other.filePreviews == filePreviews &&
      other.autoLoadMb == autoLoadMb;

  @override
  int get hashCode => Object.hash(filePreviews, autoLoadMb);
}

class MediaPrefsController extends Notifier<MediaPrefs> {
  @override
  MediaPrefs build() {
    final raw = ref.watch(prefsProvider).getString(_prefsKey);
    if (raw == null) return const MediaPrefs();
    try {
      return MediaPrefs.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (error) {
      debugPrint('Ignoring unreadable media prefs: $error');
      return const MediaPrefs();
    }
  }

  /// [commit] false while a slider is dragged: the screen follows, the disk
  /// waits for the release.
  Future<void> update(
    MediaPrefs Function(MediaPrefs) change, {
    bool commit = true,
  }) async {
    state = change(state);
    if (!commit) return;
    await ref
        .read(prefsProvider)
        .setString(_prefsKey, jsonEncode(state.toJson()));
  }
}

final mediaPrefsProvider = NotifierProvider<MediaPrefsController, MediaPrefs>(
  MediaPrefsController.new,
);

// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import 'release_feed.dart';
import 'release_version.dart';
import 'update_installer.dart';
import 'update_prefs.dart';

/// The GitHub API listing of this repository's releases, newest first.
final kReleasesApiUrl = Uri.parse(
  'https://api.github.com/repos/tmein1337/hardline/releases?per_page=30',
);

/// How long after start the first automatic check waits, so it does not
/// compete with sign-in and the first sync.
const kFirstUpdateCheckDelay = Duration(seconds: 30);

/// How often an automatic check repeats while the app stays open. Well inside
/// GitHub's 60 unauthenticated requests per hour per address.
const kUpdateCheckInterval = Duration(hours: 6);

enum UpdatePhase {
  /// Nothing has been checked yet.
  idle,
  checking,
  upToDate,
  available,
  downloading,

  /// The update was handed to the operating system (macOS: the image is open in Finder).
  handedOver,
  failed,
}

@immutable
class UpdateStatus {
  const UpdateStatus({
    this.phase = UpdatePhase.idle,
    this.release,
    this.progress,
    this.error,
    this.lastChecked,
    this.releases = const [],
  });

  final UpdatePhase phase;

  /// The newer release, once one has been found. Kept through a failed
  /// download so the user can try again.
  final ReleaseInfo? release;

  /// 0–1 while downloading, null when the size is unknown.
  final double? progress;
  final String? error;
  final DateTime? lastChecked;

  /// Every release from the last successful check, for the version list.
  final List<ReleaseInfo> releases;

  bool get busy =>
      phase == UpdatePhase.checking || phase == UpdatePhase.downloading;

  UpdateStatus copyWith({
    UpdatePhase? phase,
    ReleaseInfo? Function()? release,
    double? Function()? progress,
    String? Function()? error,
    DateTime? lastChecked,
    List<ReleaseInfo>? releases,
  }) => UpdateStatus(
    phase: phase ?? this.phase,
    release: release != null ? release() : this.release,
    progress: progress != null ? progress() : this.progress,
    error: error != null ? error() : this.error,
    lastChecked: lastChecked ?? this.lastChecked,
    releases: releases ?? this.releases,
  );
}

/// Looks for a newer release and installs it on request.
class UpdateController extends Notifier<UpdateStatus> {
  @override
  UpdateStatus build() => const UpdateStatus();

  /// Asks GitHub for the releases and compares them with this build.
  ///
  /// An [automatic] check that fails says nothing: a missing network is not
  /// worth a banner. The settings pane shows the error of a manual one.
  Future<void> check({bool automatic = false}) async {
    if (state.busy) return;
    final current = ReleaseVersion.tryParse(kAppVersion);
    if (current == null) {
      state = state.copyWith(
        phase: UpdatePhase.failed,
        error: () => 'This build has no comparable version ($kAppVersion).',
      );
      return;
    }

    final before = state;
    state = state.copyWith(phase: UpdatePhase.checking, error: () => null);
    try {
      final response = await ref
          .read(updateHttpClientProvider)
          .get(kReleasesApiUrl, headers: updateRequestHeaders(api: true))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw UpdateException(
          'GitHub answered HTTP ${response.statusCode}. Try again later.',
        );
      }
      final releases = parseReleases(jsonDecode(response.body));
      final newest = newestUpdate(
        releases,
        current: current,
        channel: ref.read(updatePrefsProvider).channel,
      );
      state = UpdateStatus(
        phase: newest == null ? UpdatePhase.upToDate : UpdatePhase.available,
        release: newest,
        lastChecked: DateTime.now(),
        releases: releases,
      );
    } catch (error) {
      debugPrint('Update check failed: $error');
      state = automatic
          ? before
          : state.copyWith(
              phase: UpdatePhase.failed,
              error: () => error is UpdateException
                  ? error.message
                  : 'Could not reach GitHub. Check the connection and try '
                        'again.',
            );
    }
  }

  /// Downloads and starts installing the release found by [check], or
  /// [target] when one is given (an older version, to go back to).
  Future<void> install([ReleaseInfo? target]) async {
    final release = target ?? state.release;
    if (release == null || state.busy) return;
    state = state.copyWith(
      phase: UpdatePhase.downloading,
      progress: () => null,
      error: () => null,
    );
    try {
      await ref
          .read(updateInstallerProvider)
          .install(
            release,
            onProgress: (progress) =>
                state = state.copyWith(progress: () => progress),
          );
      state = state.copyWith(phase: UpdatePhase.handedOver);
    } on UpdateCancelled {
      state = state.copyWith(phase: UpdatePhase.available);
    } catch (error, stack) {
      debugPrint('Update install failed: $error\n$stack');
      state = state.copyWith(
        phase: UpdatePhase.failed,
        error: () => error is UpdateException
            ? error.message
            : 'The update could not be downloaded or opened ($error). Try '
                  'again, or get it from the release page.',
      );
    }
  }
}

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateStatus>(UpdateController.new);

/// Runs the automatic checks while they are turned on. Watched from the shell.
final updateDriverProvider = Provider<void>((ref) {
  final enabled = ref.watch(
    updatePrefsProvider.select((prefs) => prefs.checkAutomatically),
  );
  // Switching channel changes the answer, so it starts a fresh round.
  ref.watch(updatePrefsProvider.select((prefs) => prefs.channel));
  if (!enabled) return;

  final controller = ref.read(updateControllerProvider.notifier);
  void run() => unawaited(controller.check(automatic: true));
  final first = Timer(kFirstUpdateCheckDelay, run);
  final repeat = Timer.periodic(kUpdateCheckInterval, (_) => run());
  ref.onDispose(() {
    first.cancel();
    repeat.cancel();
  });
});

/// The release the banner should announce, or null.
///
/// Only a release the user has not already waved away, and only while nothing
/// else is going on with it — once a download starts, the settings pane or
/// the banner's own progress shows that instead.
final updateBannerReleaseProvider = Provider<ReleaseInfo?>((ref) {
  final status = ref.watch(updateControllerProvider);
  final skipped = ref.watch(
    updatePrefsProvider.select((prefs) => prefs.skippedVersion),
  );
  final release = status.release;
  if (release == null) return null;
  if (release.version.toString() == skipped) return null;
  return release;
});

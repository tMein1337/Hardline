// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/browser_media.dart'
    if (dart.library.js_interop) '../../core/platform/browser_media_web.dart';
import '../../theme/app_layout.dart';
import '../../theme/theme_context.dart';
import '../common/context_card.dart';
import '../phone/phone_layout.dart';
import '../phone/phone_shell.dart';
import '../settings/verification/incoming_verification.dart';
import '../updates/update_banner.dart';
import '../voice/call_controller_provider.dart';
import '../voice/direct_calls/direct_call_card.dart';
import 'app_shortcuts.dart';
import 'floating/floating_shell.dart';
import 'widgets/background_workers.dart';

/// The main window: the conversation with the floating cards over it.
///
/// Watches nothing sync-related itself — each card subscribes to its own
/// provider, so a change in one cannot repaint the others.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Context cards open where the pointer went down.
    PointerTracker.ensure();
    final layout = ref.watch(layoutProvider);

    // Wraps the whole shell so a verification started on another device is
    // answerable from any screen, not only from the settings pane that lists
    // sessions.
    final shell = IncomingVerificationListener(
      child: DirectCallLayer(
        child: Scaffold(
          backgroundColor: context.colors.timelineBackground,
          body: Column(
            children: [
              const UpdateBanner(),
              // Zero-sized. Starts the activity log so it collects from the
              // first sync rather than from the first time somebody opens the
              // Home screen, and drives the sweep that clears badges left behind
              // by calls that have ended. Outside the layouts, so switching
              // layout does not restart it.
              const BackgroundWorkers(),
              Expanded(
                child: AppShortcuts(
                  child: isPhoneLayout(context)
                      ? const PhoneShell()
                      : FloatingShell(layout: layout),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!kIsWeb) return shell;
    return _ResumeAudioOnTap(child: shell);
  }
}

/// A browser plays a call's audio only after the page was tapped; any tap
/// anywhere is the one it waits for. Anywhere includes sheets, dialogs and
/// pushed pages, which are routes beside this shell rather than inside it,
/// so this listens to every pointer the app gets. On the lift: a finger's
/// pointerdown does not count as that tap for the browser, its pointerup
/// does.
class _ResumeAudioOnTap extends ConsumerStatefulWidget {
  const _ResumeAudioOnTap({required this.child});

  final Widget child;

  @override
  ConsumerState<_ResumeAudioOnTap> createState() => _ResumeAudioOnTapState();
}

class _ResumeAudioOnTapState extends ConsumerState<_ResumeAudioOnTap> {
  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    super.dispose();
  }

  void _onPointer(PointerEvent event) {
    if (event is! PointerUpEvent || !mounted) return;
    unawaited(ref.read(callControllerProvider).resumeAudio());
    resumeRendererAudio();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

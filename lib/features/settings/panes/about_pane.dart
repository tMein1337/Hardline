// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_info.dart';
import '../../../core/build_info.dart';
import '../../../theme/theme_context.dart';
import '../../../theme/typography.dart';
import '../../phone/phone_layout.dart';
import '../../shell/chat_window_scope.dart';
import '../../shell/floating/first_start_tour.dart';
import '../bug_report/bug_report_dialog.dart';
import '../widgets/hardline_mark.dart';
import '../widgets/settings_layout.dart';
import 'document_viewer.dart';
import '../../../l10n/l10n.dart';
import '../../common/notice.dart';

part 'about_floating.dart';

/// **Settings → About**, and the app's Appropriate Legal Notices.
///
/// The AGPL asks an interactive program to offer a prominent, convenient way to
/// see the copyright notice, the absence of warranty, the terms it is conveyed
/// under, and how to read the licence. Section 13 additionally requires that
/// users can get at the Corresponding Source. This pane is where the app
/// discharges all of that.
///
/// The source link points at the **exact commit this binary was built from**,
/// not at a branch: a recipient is entitled to the source for the binary they
/// have, and `main` will have moved on. See `kSourceUrlForThisBuild`.
class AboutPane extends StatelessWidget {
  const AboutPane({super.key, @visibleForTesting this.releaseTag});

  /// Stands in for the tag of a web build, which a test does not have.
  final String? releaseTag;

  @override
  Widget build(BuildContext context) {
    // Only in the browser: elsewhere Settings → Updates links the release.
    final tag = releaseTag ?? (kIsWeb ? kBuildTag : 'unknown');
    return _FloatingAbout(releaseUrl: releaseUrlForTag(tag));
  }

  static Future<void> _open(BuildContext context, String url) async {
    final notices = Notices.maybeOf(context);
    var launched = false;
    try {
      launched = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      launched = false;
    }
    if (launched) return;

    // A machine with no browser association must still be able to get at the
    // source, so the fallback puts the URL somewhere the user can use it rather
    // than reporting a dead end.
    await Clipboard.setData(ClipboardData(text: url));
    notices?.failed(l10n.couldNotOpenBrowser(url));
  }

  static Future<void> _copy(BuildContext context, String url) async {
    final notices = Notices.maybeOf(context);
    await Clipboard.setData(ClipboardData(text: url));
    notices?.done(l10n.linkCopied);
  }
}

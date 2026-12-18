// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Below this width the web build switches to the phone layout: three tabs
/// at the bottom, chats full screen, sheets instead of side cards. Above it
/// the chosen desktop layout, with nothing in between.
const kPhoneLayoutWidth = 600.0;

/// The least a finger can be expected to hit, in logical pixels.
const kPhoneTouchTarget = 44.0;

/// Lets tests run the phone layout outside a browser.
@visibleForTesting
bool debugPhoneLayoutEverywhere = false;

/// Whether [context] is laid out for a phone.
///
/// Only the web build has a phone layout: a phone runs Hardline in the
/// browser, and a narrow desktop window keeps the desktop layout it chose.
bool isPhoneLayout(BuildContext context) =>
    (kIsWeb || debugPhoneLayoutEverywhere) &&
    MediaQuery.sizeOf(context).width < kPhoneLayoutWidth;

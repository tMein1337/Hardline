// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// Counts settings stored by controllers that also change without storing,
/// while a slider is dragged. Letting go stores the value and changes nothing
/// more, so listening to the controller alone misses the moment that counts.
final settingStored = ValueNotifier<int>(0);

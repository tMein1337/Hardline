// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'call_sounds.dart';

// Stand-ins for the web build, where `playCallSound` returns before it would
// reach either.

void playWindowsCallSound(CallSound sound) {}

void playPulseCallSound(Uint8List pcm) {}

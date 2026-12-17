// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The web build's stand-in for the Windows clipboard formats: nothing is set,
/// so the caller falls back to a plain copy.
bool setWindowsClipboard(String text) => false;

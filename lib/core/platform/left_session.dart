// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

/// A session a closing browser tab takes along: where to end it, with what,
/// and the database to delete (`browser_session.dart`).
typedef LeftSession = ({Uri homeserver, String token, String database});

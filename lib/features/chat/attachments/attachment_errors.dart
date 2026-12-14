// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:matrix/matrix.dart';

import '../../../core/util/byte_format.dart';
import '../../../l10n/l10n.dart';

/// Converts upload and download failures into something worth showing a user.
///
/// The counterpart to `describeAuthError` in `auth/login_controller.dart`, and
/// for the same reason: one place where exceptions become text, so no widget
/// has to invent its own wording.
///
/// The app has no toast mechanism, so these strings surface in place — under a
/// rejected tray chip, inside a failed timeline tile, or in a save button's
/// tooltip.
String describeAttachmentError(Object error) {
  if (error is FileTooBigMatrixException) {
    return l10n.fileTooLargeServer(formatBytes(error.maxFileSize));
  }
  if (error is FileNoLongerInCacheException) {
    return l10n.fileNoLongerAvailable;
  }
  if (error is MatrixException) {
    switch (error.errcode) {
      case 'M_FORBIDDEN':
        return l10n.doNotHavePermission;
      case 'M_TOO_LARGE':
        return l10n.serverRejectedFileToo;
      case 'M_LIMIT_EXCEEDED':
        return l10n.tooManyUploadsPlease;
      default:
        return error.errorMessage;
    }
  }
  if (error is FileSystemException) {
    return l10n.couldNotReadFile;
  }
  if (error is SocketException || error is HandshakeException) {
    return l10n.couldnTReachServer;
  }
  if (error is TimeoutException) {
    return l10n.serverTookTooLong;
  }
  return error.toString();
}

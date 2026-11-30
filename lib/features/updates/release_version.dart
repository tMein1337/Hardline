// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// A release version as Hardline's tags spell it: `v0.4.0`, `0.5.0-beta.1`.
///
/// Semantic Versioning precedence, because that is what the tags follow and
/// what decides whether a release is newer than the running build. Build
/// metadata (`+7` in `pubspec.yaml`) is dropped: SemVer says it never takes
/// part in ordering, and two builds of the same version are the same release.
@immutable
class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion(
    this.major,
    this.minor,
    this.patch, [
    this.preRelease = const [],
  ]);

  /// Null for anything that is not `[v]MAJOR.MINOR.PATCH[-PRE][+BUILD]`.
  ///
  /// Lenient only about the leading `v` the tags carry; everything else has to
  /// be well-formed, so a stray tag like `nightly` is skipped rather than
  /// guessed at.
  static ReleaseVersion? tryParse(String input) {
    final match = _pattern.firstMatch(input.trim());
    if (match == null) return null;
    final pre = match.group(4);
    return ReleaseVersion(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      pre == null ? const [] : pre.split('.'),
    );
  }

  static final _pattern = RegExp(
    r'^v?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
    r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
    r'(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$',
  );

  final int major;
  final int minor;
  final int patch;

  /// The dot-separated identifiers after `-`, empty for a final release.
  final List<String> preRelease;

  bool get isPreRelease => preRelease.isNotEmpty;

  @override
  int compareTo(ReleaseVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    // A final release ranks above any pre-release of the same numbers.
    if (preRelease.isEmpty || other.preRelease.isEmpty) {
      return other.preRelease.length.sign - preRelease.length.sign;
    }
    for (var i = 0; i < preRelease.length && i < other.preRelease.length; i++) {
      final c = _compareIdentifier(preRelease[i], other.preRelease[i]);
      if (c != 0) return c;
    }
    return preRelease.length.compareTo(other.preRelease.length);
  }

  static int _compareIdentifier(String a, String b) {
    final na = int.tryParse(a);
    final nb = int.tryParse(b);
    if (na != null && nb != null) return na.compareTo(nb);
    // Numeric identifiers always rank below alphanumeric ones.
    if (na != null) return -1;
    if (nb != null) return 1;
    return a.compareTo(b);
  }

  bool operator >(ReleaseVersion other) => compareTo(other) > 0;

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion && compareTo(other) == 0;

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, Object.hashAll(preRelease));

  @override
  String toString() =>
      '$major.$minor.$patch${isPreRelease ? '-${preRelease.join('.')}' : ''}';
}

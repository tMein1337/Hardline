// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// A point on the map, as a `geo:` URI carries it.
@immutable
class GeoPoint {
  const GeoPoint(this.latitude, this.longitude, {this.uncertainty});

  final double latitude;
  final double longitude;

  /// Metres, when the sender said.
  final double? uncertainty;

  bool get isValid =>
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  /// `geo:52.52,13.405` (and `;u=20` when known).
  String get uri {
    final u = uncertainty;
    return 'geo:${_fmt(latitude)},${_fmt(longitude)}'
        '${u == null ? '' : ';u=${_fmt(u)}'}';
  }

  /// `52.52000, 13.40500`, for people.
  String get label =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

  /// The point on openstreetmap.org, with a marker.
  Uri get openStreetMap => Uri.https('www.openstreetmap.org', '/', {
    'mlat': _fmt(latitude),
    'mlon': _fmt(longitude),
  }).replace(fragment: 'map=16/${_fmt(latitude)}/${_fmt(longitude)}');

  static String _fmt(double v) {
    final text = v.toStringAsFixed(6);
    return text.contains('.')
        ? text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '')
        : text;
  }

  @override
  bool operator ==(Object other) =>
      other is GeoPoint &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.uncertainty == uncertainty;

  @override
  int get hashCode => Object.hash(latitude, longitude, uncertainty);
}

/// Reads a `geo:` URI. Null when it is not one.
GeoPoint? parseGeoUri(String? text) {
  if (text == null) return null;
  final match = RegExp(
    r'^geo:(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)(?:,-?\d+(?:\.\d+)?)?(.*)$',
    caseSensitive: false,
  ).firstMatch(text.trim());
  if (match == null) return null;
  final u = RegExp(r';u=(\d+(?:\.\d+)?)').firstMatch(match[3] ?? '');
  final point = GeoPoint(
    double.parse(match[1]!),
    double.parse(match[2]!),
    uncertainty: u == null ? null : double.parse(u[1]!),
  );
  return point.isValid ? point : null;
}

/// Reads what somebody pastes to say where: `52.52, 13.405`, a `geo:` URI,
/// or a link from OpenStreetMap, Google Maps or Apple Maps.
GeoPoint? parseLocationInput(String input) {
  final text = input.trim();
  if (parseGeoUri(text) case final point?) return point;

  const number = r'(-?\d{1,3}(?:\.\d+)?)';
  GeoPoint? pair(RegExpMatch? m) {
    if (m == null) return null;
    final p = GeoPoint(double.parse(m[1]!), double.parse(m[2]!));
    return p.isValid ? p : null;
  }

  // Plain coordinates.
  if (pair(RegExp('^$number\\s*[,; ]\\s*$number\$').firstMatch(text))
      case final p?) {
    return p;
  }

  final uri = Uri.tryParse(text);
  if (uri == null || !uri.hasScheme) return null;
  final q = uri.queryParameters;

  // openstreetmap.org/?mlat=..&mlon=.. or #map=zoom/lat/lon
  if (q['mlat'] != null && q['mlon'] != null) {
    final p = GeoPoint(
      double.tryParse(q['mlat']!) ?? 999,
      double.tryParse(q['mlon']!) ?? 999,
    );
    if (p.isValid) return p;
  }
  if (pair(RegExp('map=\\d+/$number/$number').firstMatch(uri.fragment))
      case final p?) {
    return p;
  }
  // Google Maps: /@lat,lon,zoom or ?q=lat,lon / ?query=lat,lon;
  // Apple Maps: ?ll=lat,lon or ?q=lat,lon.
  if (pair(RegExp('@$number,$number').firstMatch(uri.path)) case final p?) {
    return p;
  }
  for (final key in const ['q', 'query', 'll', 'sll', 'center']) {
    final value = q[key];
    if (value == null) continue;
    if (pair(RegExp('^$number\\s*,\\s*$number\$').firstMatch(value.trim()))
        case final p?) {
      return p;
    }
  }
  return null;
}

/// The content of an `m.location` message, with the extensible-events
/// fields (MSC3488) Element reads beside the classic `geo_uri`.
Map<String, Object?> locationContent(
  GeoPoint point, {
  String? description,
  DateTime? at,
}) {
  final text = description == null || description.trim().isEmpty
      ? 'Location ${point.uri}'
      : '${description.trim()} ${point.uri}';
  final ts = (at ?? DateTime.now()).millisecondsSinceEpoch;
  return {
    'msgtype': 'm.location',
    'body': text,
    'geo_uri': point.uri,
    'org.matrix.msc1767.text': text,
    'org.matrix.msc3488.location': {
      'uri': point.uri,
      if (description != null && description.trim().isNotEmpty)
        'description': description.trim(),
    },
    // A pin somebody chose, not where the sender is standing: this client
    // has no way to know that.
    'org.matrix.msc3488.asset': {'type': 'm.pin'},
    'org.matrix.msc3488.ts': ts,
  };
}

/// The point and description of an `m.location` message's content.
({GeoPoint point, String? description})? readLocation(
  Map<String, Object?> content,
) {
  final extensible = content['org.matrix.msc3488.location'];
  final fromExtensible = extensible is Map
      ? parseGeoUri(extensible['uri'] as String?)
      : null;
  final point = fromExtensible ?? parseGeoUri(content['geo_uri'] as String?);
  if (point == null) return null;
  final description = extensible is Map
      ? extensible['description'] as String?
      : null;
  return (point: point, description: description);
}

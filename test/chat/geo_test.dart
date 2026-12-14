// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/chat/location/geo.dart';

void main() {
  test('geo URIs, with and without uncertainty', () {
    expect(parseGeoUri('geo:52.52,13.405'), const GeoPoint(52.52, 13.405));
    expect(
      parseGeoUri('geo:-33.8,151.2;u=35'),
      const GeoPoint(-33.8, 151.2, uncertainty: 35),
    );
    expect(parseGeoUri('geo:95,0'), isNull);
    expect(parseGeoUri('52.52,13.405'), isNull);
  });

  test('what people paste', () {
    const berlin = GeoPoint(52.5163, 13.3777);
    expect(parseLocationInput('52.5163, 13.3777'), berlin);
    expect(parseLocationInput('52.5163 13.3777'), berlin);
    expect(
      parseLocationInput(
        'https://www.openstreetmap.org/?mlat=52.5163&mlon=13.3777#map=17/52.5163/13.3777',
      ),
      berlin,
    );
    expect(
      parseLocationInput(
        'https://www.openstreetmap.org/#map=17/52.5163/13.3777',
      ),
      berlin,
    );
    expect(
      parseLocationInput(
        'https://www.google.com/maps/place/Brandenburger+Tor/@52.5163,13.3777,17z',
      ),
      berlin,
    );
    expect(
      parseLocationInput('https://maps.apple.com/?ll=52.5163,13.3777'),
      berlin,
    );
    expect(parseLocationInput('somewhere nice'), isNull);
  });

  test('a location message round-trips', () {
    const point = GeoPoint(52.5163, 13.3777);
    final content = locationContent(point, description: 'Gate');
    expect(content['msgtype'], 'm.location');
    expect(content['geo_uri'], 'geo:52.5163,13.3777');
    final read = readLocation(content)!;
    expect(read.point, point);
    expect(read.description, 'Gate');
  });

  test('a classic location without the extensible fields is read', () {
    final read = readLocation({'msgtype': 'm.location', 'geo_uri': 'geo:1,2'});
    expect(read!.point, const GeoPoint(1, 2));
    expect(read.description, isNull);
  });
}

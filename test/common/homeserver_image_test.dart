// SPDX-FileCopyrightText: 2026 Mein1337
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hardline/features/common/homeserver_image.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9'
  'awAAAABJRU5ErkJggg==',
);

void main() {
  final uri = Uri.parse('https://example.org/picture');
  const headers = {'authorization': 'Bearer token'};

  Future<ImageInfo> load(http.Client client) {
    final done = Completer<ImageInfo>();
    ClientImage(uri, headers: headers, client: client)
        .resolve(ImageConfiguration.empty)
        .addListener(
          ImageStreamListener(
            (image, _) => done.complete(image),
            onError: (error, _) => done.completeError(error),
          ),
        );
    return done.future;
  }

  testWidgets('loads through the client, with the token', (tester) async {
    http.BaseRequest? sent;
    await tester.runAsync(() async {
      final info = await load(
        MockClient((request) async {
          sent = request;
          return http.Response.bytes(_png, 200);
        }),
      );
      expect(info.image.width, 1);
    });
    expect(sent!.url, uri);
    expect(sent!.headers['authorization'], 'Bearer token');
  });

  testWidgets('fails on an error status', (tester) async {
    await tester.runAsync(
      () => expectLater(
        load(MockClient((_) async => http.Response('', 401))),
        throwsA(isA<NetworkImageLoadException>()),
      ),
    );
  });
}

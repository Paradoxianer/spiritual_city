import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/multiplayer/mp_link.dart';
import 'package:spiritual_city/src/features/multiplayer/mp_session.dart';

// ignore: avoid_relative_lib_imports
import '../../server/lib/relay_rooms.dart';

/// The real relay on a local socket: host opens, guest joins and gets the
/// city, positions flow both ways.
void main() {
  late HttpServer server;
  late Uri relay;

  setUp(() async {
    final rooms = RelayRooms();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    relay = Uri.parse('ws://127.0.0.1:${server.port}');
    server.listen((req) async {
      final socket = await WebSocketTransformer.upgrade(req);
      final conn = rooms.connect(socket.add);
      socket.listen((d) => conn.onMessage(d as String), onDone: conn.onClose);
    });
  });

  tearDown(() => server.close(force: true));

  test('host → code → guest joins and receives the city', () async {
    final host = await MpLink.host(relay);
    expect(host.code, hasLength(6));
    host.messages.listen((m) {
      if (m['t'] == 'guest+') {
        host.send({
          't': 'snap',
          'to': m['id'],
          'save': {'difficulty': 1, 'seed': 42, 'citySize': 0, 'state': {'worldSeed': 42}},
        });
      }
    });
    final save = await MpSession.join(relay, host.code.toLowerCase());
    expect(save.seed, 42);
    expect(save.gameState['worldSeed'], 42);
    final guest = MpSession.take()!;
    expect(guest.myId, 1);

    final atHost = host.messages.firstWhere((m) => m['t'] == 'pos');
    guest.send({'t': 'pos', 'x': 1.0, 'y': 2.0, 'w': true});
    expect((await atHost)['from'], 1);

    final atGuest = guest.messages.firstWhere((m) => m['t'] == 'pastors');
    host.send({'t': 'pastors', 'list': []});
    expect((await atGuest)['list'], isEmpty);

    final closed = guest.messages.firstWhere((m) => m['t'] == 'closed');
    await host.close();
    await closed;
  });

  test('wrong code → noroom', () async {
    await expectLater(MpLink.join(relay, 'XXXXXX'),
        throwsA(isA<MpException>().having((e) => e.why, 'why', 'noroom')));
  });
}

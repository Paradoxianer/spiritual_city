import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

// ignore: avoid_relative_lib_imports
import '../../server/lib/relay_rooms.dart';

class _Socket {
  _Socket(RelayRooms rooms) {
    conn = rooms.connect((m) => inbox.add(jsonDecode(m) as Map<String, dynamic>));
  }
  late final RelayConnection conn;
  final List<Map<String, dynamic>> inbox = [];
  void send(Map<String, Object?> m) => conn.onMessage(jsonEncode(m));
  Map<String, dynamic> get last => inbox.last;
}

void main() {
  late RelayRooms rooms;
  late _Socket host;
  late String code;

  setUp(() {
    rooms = RelayRooms(random: Random(1));
    host = _Socket(rooms)..send({'t': 'host'});
    code = host.last['code'] as String;
  });

  test('host opens a room with a readable code', () {
    expect(code, hasLength(RelayRooms.codeLength));
    expect(code, matches(RegExp(r'^[A-HJ-KM-NP-Z2-9]+$')));
    expect(rooms.roomCount, 1);
  });

  test('a guest joins and both hear of it', () {
    final g = _Socket(rooms)..send({'t': 'join', 'code': code.toLowerCase()});
    expect(g.last, {'t': 'joined', 'you': 1});
    expect(host.last, {'t': 'guest+', 'id': 1});
  });

  test('unknown code → error', () {
    final g = _Socket(rooms)..send({'t': 'join', 'code': 'NOPE22'});
    expect(g.last, {'t': 'error', 'why': 'noroom'});
  });

  test('host broadcasts or sends to one guest; guests reach only the host', () {
    final a = _Socket(rooms)..send({'t': 'join', 'code': code});
    final b = _Socket(rooms)..send({'t': 'join', 'code': code});
    host.send({'t': 'pos', 'x': 1});
    expect(a.last['t'], 'pos');
    expect(b.last['t'], 'pos');
    host.send({'t': 'snap', 'to': 2});
    expect(b.last['t'], 'snap');
    expect(a.last['t'], 'pos');
    a.send({'t': 'cmd'});
    expect(host.last, {'t': 'cmd', 'from': 1});
    expect(b.last['t'], 'snap');
  });

  test('leaving: guest → host is told; host → room closes', () {
    final a = _Socket(rooms)..send({'t': 'join', 'code': code});
    a.conn.onClose();
    expect(host.last, {'t': 'guest-', 'id': 1});
    final b = _Socket(rooms)..send({'t': 'join', 'code': code});
    host.conn.onClose();
    expect(b.last, {'t': 'closed'});
    expect(rooms.roomCount, 0);
  });

  test('garbage is ignored', () {
    host.conn.onMessage('not json');
    host.conn.onMessage('[1,2]');
    expect(host.inbox, hasLength(1));
  });
}

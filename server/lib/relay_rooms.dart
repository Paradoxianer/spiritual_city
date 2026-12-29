import 'dart:convert';
import 'dart:math';

/// Sends one text frame to a connection.
typedef RelaySend = void Function(String message);

/// 🤝 Rooms of the multiplayer relay (#256, host model).
///
/// The founder's game is the city's authority; the relay only passes
/// messages on and knows nothing about the game:
///
/// * `{"t":"host"}` opens a room → `{"t":"room","code":"K7QF2M"}`
/// * `{"t":"join","code":…}` → `{"t":"joined","you":3}` to the guest and
///   `{"t":"guest+","id":3}` to the host (or `{"t":"error","why":"noroom"}`)
/// * host → guests: any other message; with `"to":id` only to that guest
/// * guest → host: any other message, stamped with `"from":id`
/// * a guest leaves → `{"t":"guest-","id":3}` to the host
/// * the host leaves → `{"t":"closed"}` to every guest, the room is gone
///
/// Pure Dart without I/O, so it is tested without sockets.
class RelayRooms {
  RelayRooms({Random? random}) : _random = random ?? Random.secure();

  final Random _random;
  final Map<String, _Room> _rooms = {};

  /// Guests per room besides the host.
  static const int maxGuests = 7;

  /// No 0/O, 1/I/L – codes are read out and typed on phones.
  static const String _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  static const int codeLength = 6;

  int get roomCount => _rooms.length;

  RelayConnection connect(RelaySend send) => RelayConnection._(this, send);

  String _newCode() {
    while (true) {
      final code = String.fromCharCodes([
        for (var i = 0; i < codeLength; i++) _alphabet.codeUnitAt(_random.nextInt(_alphabet.length)),
      ]);
      if (!_rooms.containsKey(code)) return code;
    }
  }
}

class _Room {
  _Room(this.code, this.host);
  final String code;
  final RelayConnection host;
  final Map<int, RelayConnection> guests = {};
  int _nextId = 1;
}

/// One socket's view of the relay.
class RelayConnection {
  RelayConnection._(this._rooms, this._send);

  final RelayRooms _rooms;
  final RelaySend _send;
  _Room? _room;

  /// Own id in the room: 0 for the host, 1… for guests, null before.
  int? id;

  void _out(Map<String, Object?> m) => _send(jsonEncode(m));

  void onMessage(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, dynamic>) return;
    final room = _room;
    if (room == null) {
      switch (decoded['t']) {
        case 'host':
          final r = _Room(_rooms._newCode(), this);
          _rooms._rooms[r.code] = r;
          _room = r;
          id = 0;
          _out({'t': 'room', 'code': r.code});
        case 'join':
          final code = '${decoded['code'] ?? ''}'.toUpperCase().trim();
          final r = _rooms._rooms[code];
          if (r == null) return _out({'t': 'error', 'why': 'noroom'});
          if (r.guests.length >= RelayRooms.maxGuests) return _out({'t': 'error', 'why': 'full'});
          final gid = r._nextId++;
          r.guests[gid] = this;
          _room = r;
          id = gid;
          _out({'t': 'joined', 'you': gid});
          r.host._out({'t': 'guest+', 'id': gid});
      }
      return;
    }
    if (id == 0) {
      final to = decoded['to'];
      if (to is int) {
        room.guests[to]?._send(raw);
      } else {
        for (final g in room.guests.values) {
          g._send(raw);
        }
      }
    } else {
      decoded['from'] = id;
      room.host._out(decoded);
    }
  }

  void onClose() {
    final room = _room;
    if (room == null) return;
    _room = null;
    if (id == 0) {
      _rooms._rooms.remove(room.code);
      for (final g in room.guests.values) {
        g._room = null;
        g._out({'t': 'closed'});
      }
      room.guests.clear();
    } else {
      room.guests.remove(id);
      room.host._out({'t': 'guest-', 'id': id});
    }
  }
}

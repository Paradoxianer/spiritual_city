import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// 🤝 Connection to the multiplayer relay (see `server/lib/relay_rooms.dart`).
///
/// The founder ([isHost]) runs the city; guests send commands to the host
/// and receive what changed. The relay only passes messages on.
class MpLink {
  MpLink._(this._channel, {required this.isHost});

  static final _log = Logger('MpLink');

  final WebSocketChannel _channel;
  final bool isHost;

  /// Room code (shown by the host, typed in by guests).
  String code = '';

  /// Own id in the room: 0 = host, 1… = guests.
  int myId = 0;

  final _messages = StreamController<Map<String, dynamic>>.broadcast();

  /// Everything arriving after the handshake.
  Stream<Map<String, dynamic>> get messages => _messages.stream;

  bool _open = true;
  bool get isOpen => _open;

  /// Opens a room as host.
  static Future<MpLink> host(Uri relay) async {
    final link = await _connect(relay, isHost: true);
    link.send({'t': 'host'});
    final reply = await link._first();
    if (reply['t'] != 'room') throw MpException('${reply['why'] ?? reply['t']}');
    link.code = reply['code'] as String;
    return link;
  }

  /// Joins the room [code] as guest.
  static Future<MpLink> join(Uri relay, String code) async {
    final link = await _connect(relay, isHost: false);
    link.send({'t': 'join', 'code': code});
    final reply = await link._first();
    if (reply['t'] != 'joined') throw MpException('${reply['why'] ?? reply['t']}');
    link
      ..code = code.toUpperCase().trim()
      ..myId = reply['you'] as int;
    return link;
  }

  static Future<MpLink> _connect(Uri relay, {required bool isHost}) async {
    final channel = WebSocketChannel.connect(relay);
    await channel.ready.timeout(const Duration(seconds: 8));
    final link = MpLink._(channel, isHost: isHost);
    channel.stream.listen(
      (data) {
        if (data is! String) return;
        try {
          final m = jsonDecode(data);
          if (m is Map<String, dynamic>) link._messages.add(m);
        } on FormatException {
          _log.warning('bad message');
        }
      },
      onDone: link._closed,
      onError: (Object e) {
        _log.warning('relay error: $e');
        link._closed();
      },
    );
    return link;
  }

  Future<Map<String, dynamic>> _first() =>
      messages.first.timeout(const Duration(seconds: 8));

  void _closed() {
    if (!_open) return;
    _open = false;
    _messages
      ..add(const {'t': 'closed'})
      ..close();
  }

  void send(Map<String, Object?> message) {
    if (_open) _channel.sink.add(jsonEncode(message));
  }

  Future<void> close() async {
    await _channel.sink.close();
    _closed();
  }
}

class MpException implements Exception {
  MpException(this.why);
  final String why;
  @override
  String toString() => 'MpException($why)';
}

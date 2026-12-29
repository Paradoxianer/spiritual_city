import 'dart:io';

import 'package:spiritual_city_relay/relay_rooms.dart';

/// 🤝 Multiplayer relay: `dart run server/bin/relay.dart [port]`
/// (default 8787). Clients connect to ws://<host>:<port>/.
Future<void> main(List<String> args) async {
  final port = args.isNotEmpty ? int.parse(args.first) : 8787;
  final rooms = RelayRooms();
  final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
  stdout.writeln('relay on ws://0.0.0.0:$port');
  await for (final request in server) {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      request.response
        ..statusCode = HttpStatus.ok
        ..write('spiritual city relay – ${rooms.roomCount} rooms')
        ..close();
      continue;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    socket.pingInterval = const Duration(seconds: 20);
    final conn = rooms.connect(socket.add);
    socket.listen(
      (data) {
        if (data is String && data.length <= 8 * 1024 * 1024) conn.onMessage(data);
      },
      onDone: conn.onClose,
      onError: (_) => conn.onClose(),
      cancelOnError: true,
    );
  }
}

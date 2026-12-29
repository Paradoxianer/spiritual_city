import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/service_locator.dart';
import '../../core/i18n/app_strings.dart';
import '../game/presentation/spirit_world_game.dart';
import '../menu/domain/menu_service.dart';
import 'mp_link.dart';
import 'mp_session.dart';

String _why(Object e) => switch (e) {
      MpException(why: 'noroom') => AppStrings.get('mp.noroom'),
      MpException(why: 'full') => AppStrings.get('mp.full'),
      _ => AppStrings.get('mp.error'),
    };

Uri? _relayUri(String text) {
  final u = Uri.tryParse(text.trim());
  return u != null && (u.scheme == 'ws' || u.scheme == 'wss') ? u : null;
}

/// 🤝 Pause menu: open the running city for friends (or close it again).
Future<void> showOpenCityDialog(BuildContext context, SpiritWorldGame game) =>
    showDialog<void>(context: context, builder: (_) => _OpenCityDialog(game));

/// 🤝 Main menu: join a friend's city by code.
Future<void> showJoinCityDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _JoinCityDialog());

class _OpenCityDialog extends StatefulWidget {
  const _OpenCityDialog(this.game);
  final SpiritWorldGame game;
  @override
  State<_OpenCityDialog> createState() => _OpenCityDialogState();
}

class _OpenCityDialogState extends State<_OpenCityDialog> {
  final _server = TextEditingController(text: getIt<MenuService>().relayUrl);
  bool _busy = false;
  String? _error;

  Future<void> _open() async {
    final uri = _relayUri(_server.text);
    if (uri == null) return setState(() => _error = AppStrings.get('mp.error'));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await getIt<MenuService>().setRelayUrl(_server.text);
      await widget.game.openCity(uri);
    } catch (e) {
      _error = _why(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.game.mpCode.value;
    return AlertDialog(
      title: Text('🤝 ${AppStrings.get('mp.title')}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        if (code == null)
          TextField(controller: _server, decoration: InputDecoration(labelText: AppStrings.get('mp.server')))
        else ...[
          Text(AppStrings.get('mp.codeHint')),
          const SizedBox(height: 12),
          SelectableText(code,
              style: const TextStyle(fontSize: 36, fontWeight: FontWeight.bold, letterSpacing: 6)),
          const SizedBox(height: 8),
          Text('👥 ${widget.game.remotePastors.length + 1}'),
        ],
        if (_error != null) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        ),
      ]),
      actions: [
        if (code != null)
          TextButton(
            onPressed: () async {
              await widget.game.leaveMultiplayer();
              if (context.mounted) Navigator.of(context).pop();
            },
            child: Text(AppStrings.get('mp.leave')),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(AppStrings.get('mp.cancel'))),
        if (code == null)
          FilledButton(onPressed: _busy ? null : _open, child: Text(AppStrings.get('mp.open'))),
      ],
    );
  }
}

class _JoinCityDialog extends StatefulWidget {
  const _JoinCityDialog();
  @override
  State<_JoinCityDialog> createState() => _JoinCityDialogState();
}

class _JoinCityDialogState extends State<_JoinCityDialog> {
  final _server = TextEditingController(text: getIt<MenuService>().relayUrl);
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _join() async {
    final uri = _relayUri(_server.text);
    if (uri == null) return setState(() => _error = AppStrings.get('mp.error'));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await getIt<MenuService>().setRelayUrl(_server.text);
      final save = await MpSession.join(uri, _code.text);
      if (!mounted) return;
      Navigator.of(context).pop();
      GoRouter.of(context).go('/game', extra: save);
      return;
    } catch (e) {
      _error = _why(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('🤝 ${AppStrings.get('mp.join')}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: _server, decoration: InputDecoration(labelText: AppStrings.get('mp.server'))),
          TextField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            autofocus: true,
            decoration: InputDecoration(labelText: AppStrings.get('mp.code')),
            onSubmitted: (_) => _busy ? null : _join(),
          ),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
          if (_error != null) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(AppStrings.get('mp.cancel'))),
          FilledButton(onPressed: _busy ? null : _join, child: Text(AppStrings.get('mp.join'))),
        ],
      );
}

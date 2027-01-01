import 'dart:convert';

import 'package:flame/components.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/game/presentation/components/cell_component.dart';
import 'package:spiritual_city/src/features/game/presentation/spirit_world_game.dart';
import 'package:spiritual_city/src/features/menu/domain/models/difficulty.dart';
import 'package:spiritual_city/src/features/menu/domain/models/game_save.dart';

Map<String, dynamic> wire(Map<String, dynamic> m) => jsonDecode(jsonEncode(m)) as Map<String, dynamic>;

void main() {
  // 🤝 One city for everyone: what the guest does reaches the founder,
  // what happens in the founder's city reaches the guest – without echo.
  testWidgets('ground, people and neighbourhoods go both ways', (tester) async {
    Future<SpiritWorldGame> load() async {
      final g = SpiritWorldGame(
          gameSave: GameSave(id: 'w', name: 'w', createdAt: DateTime(2026), difficulty: Difficulty.normal, seed: 7));
      await tester.runAsync(() async {
        g.onGameResize(Vector2(800, 600));
        // ignore: invalid_use_of_internal_member
        await g.load();
        // ignore: invalid_use_of_internal_member
        g.mount();
        g.update(0);
        await g.ready();
      });
      return g;
    }

    final host = await load();
    final guest = await load();
    host.mpRememberAll();
    guest.mpRememberAll();
    final at = guest.player.position.clone();
    final x = (at.x / CellComponent.cellSize).floor(), y = (at.y / CellComponent.cellSize).floor();

    // The guest prays the ground green and leads someone to faith.
    final before = host.grid.getCell(x, y)!.spiritualState;
    guest.grid.getCell(x, y)!.spiritualState = (before + 0.5).clamp(-1.0, 1.0);
    final person = guest.chunkManager.allActiveNPCs
        .firstWhere((c) => !c.model.isConverted && c.position.distanceTo(at) < 800)
        .model;
    person.isConverted = true;
    guest.progress.celebratedQuarters.add('9,9');

    final acts = guest.mpCollectActs()!;
    expect(acts['t'], 'acts');
    host.mpApplyActs(at, wire(acts));
    expect(host.grid.getCell(x, y)!.spiritualState, closeTo(guest.grid.getCell(x, y)!.spiritualState, 0.002));
    final there = host.chunkManager.findNpcComponent(person.id)!.model;
    expect(there.isConverted, isTrue);
    expect(host.progress.church.members.containsKey(person.id), isTrue);
    expect(host.progress.celebratedQuarters, contains('9,9'));
    expect(guest.mpCollectActs(), isNull, reason: 'reported once');

    // The founder's city answers: the guest takes it without sending it back.
    final sync = host.mpCollectSync([at])!;
    guest.mpApplySync(wire(sync));
    expect(guest.progress.church.members.containsKey(person.id), isTrue);
    expect(guest.mpCollectActs(), isNull, reason: 'no echo');

    // Something happens in the founder's city near the guest.
    host.grid.getCell(x + 1, y)!.spiritualState = -0.8;
    final sync2 = host.mpCollectSync([at])!;
    guest.mpApplySync(wire(sync2));
    expect(guest.grid.getCell(x + 1, y)!.spiritualState, closeTo(-0.8, 0.001));
    expect(guest.mpCollectActs(), isNull);
    expect(host.mpCollectSync([at]), isNull, reason: 'nothing new');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a guest\'s changes far from the guest are not taken', (tester) async {
    final host = SpiritWorldGame(
        gameSave: GameSave(id: 'f', name: 'f', createdAt: DateTime(2026), difficulty: Difficulty.normal, seed: 7));
    await tester.runAsync(() async {
      host.onGameResize(Vector2(800, 600));
      await host.onLoad();
    });
    final p = host.player.position;
    final x = (p.x / CellComponent.cellSize).floor(), y = (p.y / CellComponent.cellSize).floor();
    final before = host.grid.getCell(x, y)!.spiritualState;
    host.mpApplyActs(p + Vector2(100000, 0), {
      'c': [x, y, 500, 0],
    });
    expect(host.grid.getCell(x, y)!.spiritualState, before);
  });
}

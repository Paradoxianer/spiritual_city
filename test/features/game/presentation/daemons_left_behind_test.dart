import 'package:flame/components.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/game/presentation/components/cell_component.dart';
import 'package:spiritual_city/src/features/game/presentation/components/daemon_component.dart';
import 'package:spiritual_city/src/features/game/presentation/spirit_world_game.dart';
import 'package:spiritual_city/src/features/menu/domain/models/difficulty.dart';

void main() {
  // Playtest 2027-01-01: after skipping waves, leaving simply made the
  // daemons vanish. Now those left behind roam off and burst – the ground
  // around turns red.
  testWidgets('daemons left behind burst and redden the city', (tester) async {
    final g = SpiritWorldGame(difficulty: Difficulty.normal);
    await tester.runAsync(() async {
      g.onGameResize(Vector2(412, 860));
      // ignore: invalid_use_of_internal_member
      await g.load();
      // ignore: invalid_use_of_internal_member
      g.mount();
      g.update(0);
      await g.ready();
    });
    g.tutorialService.completeTutorial();
    g.gainFaith(500);

    double ground() {
      final px = (g.player.position.x / CellComponent.cellSize).floor();
      final py = (g.player.position.y / CellComponent.cellSize).floor();
      var sum = 0.0;
      for (var dy = -25; dy <= 25; dy++) {
        for (var dx = -25; dx <= 25; dx++) {
          sum += g.grid.getCell(px + dx, py + dy)?.spiritualState ?? 0;
        }
      }
      return sum;
    }

    g.toggleWorld(); // in: 🌊1 comes at once
    await tester.runAsync(() async {
      g.update(0.016);
      await g.ready();
    });
    final waveDaemons = g.world.children.whereType<DaemonComponent>().where((d) => d.model.hostNpcId == null);
    expect(waveDaemons, isNotEmpty);
    final before = ground();

    g.toggleWorld(); // out, leaving them behind
    await tester.runAsync(() async {
      g.update(0.016);
      await g.ready();
    });
    expect(waveDaemons, isEmpty);
    expect(ground(), lessThan(before));
    expect(g.lootPickupMessage.value, startsWith('👹💥'));
    await tester.pump(const Duration(seconds: 5));
  });
}

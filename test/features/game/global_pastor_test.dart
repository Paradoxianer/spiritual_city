import 'dart:io';

import 'package:flame/components.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:spiritual_city/src/features/game/domain/services/city_crossing.dart';
import 'package:spiritual_city/src/features/game/presentation/spirit_world_game.dart';
import 'package:spiritual_city/src/features/menu/data/menu_repository.dart';
import 'package:spiritual_city/src/features/menu/domain/models/difficulty.dart';
import 'package:spiritual_city/src/features/menu/domain/models/game_save.dart';

void main() {
  // Playtest 2026-12-31: days of levelling must not start over in another
  // city (or online) – one pastor per device goes into every city.
  testWidgets('the pastor of one city comes into another, the city stays behind', (tester) async {
    final a = GameSave(id: 'a', name: 'a', createdAt: DateTime(2026), difficulty: Difficulty.normal, seed: 7);
    final g1 = SpiritWorldGame(gameSave: a);
    await tester.runAsync(() async {
      g1.onGameResize(Vector2(800, 600));
      await g1.onLoad();
    });
    g1.progress.addInsight(42);
    g1.progress.faithStage.add(800);
    g1.progress.awakenedQuarters.add('0,0');
    final pastor = CityCrossing.carry(g1.progress.toJson());

    final b = GameSave(id: 'b', name: 'b', createdAt: DateTime(2026), difficulty: Difficulty.normal, seed: 9);
    final g2 = SpiritWorldGame(gameSave: b, pastor: pastor);
    await tester.runAsync(() async {
      g2.onGameResize(Vector2(800, 600));
      await g2.onLoad();
    });
    expect(g2.progress.insight, 42);
    expect(g2.progress.faithStage.stage, g1.progress.faithStage.stage);
    expect(g2.progress.awakenedQuarters, isEmpty);
  });

  test('the pastor is kept on the device', () async {
    Hive.init(Directory.systemTemp.createTempSync('pastor').path);
    final repo = MenuRepository();
    expect(await repo.loadPastor(), isNull);
    await repo.savePastor({'insight': 7, 'stages': {'faith': {'stage': 3, 'total': 800.0}}});
    final p = await repo.loadPastor();
    expect(p!['insight'], 7);
    expect((p['stages'] as Map)['faith'], {'stage': 3, 'total': 800.0});
    await Hive.close();
  });
}

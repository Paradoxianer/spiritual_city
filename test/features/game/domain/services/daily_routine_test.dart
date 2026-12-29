import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/game/domain/models/cell_object.dart';
import 'package:spiritual_city/src/features/game/domain/services/daily_routine.dart';

void main() {
  group('DailyRoutine', () {
    test('same person, same clock → same leg and errand', () {
      const id = 'npc_b_16_144_0';
      for (final clock in [0.0, 30.0, 123.4, 999.0]) {
        final leg = DailyRoutine.leg(id, clock);
        expect(DailyRoutine.leg(id, clock), leg);
        expect(DailyRoutine.pick(id, leg, ['a', 'b', 'c']), DailyRoutine.pick(id, leg, ['a', 'b', 'c']));
      }
    });

    test('everyone alternates between home and out', () {
      const id = 'npc_b_0_0_1';
      final legs = [for (var t = 0.0; t < 400; t += DailyRoutine.legSeconds) DailyRoutine.isOut(id, t)];
      for (var i = 1; i < legs.length; i++) {
        expect(legs[i], isNot(legs[i - 1]));
      }
    });

    test('people do not all leave at once', () {
      final out = [for (var i = 0; i < 50; i++) DailyRoutine.isOut('npc_b_${i}_7_0', 10)];
      expect(out.where((o) => o).length, inInclusiveRange(10, 40));
    });

    test('homes are no errands', () {
      expect(DailyRoutine.isErrand(BuildingType.house), isFalse);
      expect(DailyRoutine.isErrand(BuildingType.apartment), isFalse);
      expect(DailyRoutine.isErrand(BuildingType.pastorHouse), isFalse);
      expect(DailyRoutine.isErrand(BuildingType.shop), isTrue);
      expect(DailyRoutine.isErrand(BuildingType.church), isTrue);
    });
  });
}

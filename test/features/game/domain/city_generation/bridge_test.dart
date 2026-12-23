import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/game/domain/city_generation/city_layout.dart';
import 'package:spiritual_city/src/features/menu/domain/models/city_size.dart';

void main() {
  // Playtest 2026-12-13: a real bridge out of the won city.
  test('the bridge leads from the city edge over the river to the far bank', () {
    for (final size in CitySize.values) {
      final l = CityLayout(size);
      final b = l.bridge;
      expect(b.y, l.spawnCell.$2, reason: '$size: on the pastor\'s boulevard');
      expect(l.containsCell(b.fromX - 1, b.y), isTrue, reason: '$size: starts at the city');
      expect(l.containsCell(b.fromX, b.y), isFalse, reason: '$size');
      final river = [for (var x = b.fromX; x <= b.toX; x++) if (l.isBorderRiver(x, b.y)) x];
      expect(river, isNotEmpty, reason: '$size: crosses the river');
      expect(b.toX, greaterThan(river.last), reason: '$size: to the far bank');
      expect(l.edgeDistance(b.toX, b.y), greaterThanOrEqualTo(CityLayout.bridgeCrossAt), reason: '$size');
      expect(l.isBridge(b.fromX, b.y + 1), isTrue);
      expect(l.isBridge(b.fromX, b.y + 2), isFalse);
    }
  });
}

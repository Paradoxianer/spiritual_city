import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/game/domain/models/player_progress.dart';

// Playtest 2026-12-05: after a level-up the cyan strip starts over – also
// from stage 6 on (it used to start at about a fifth there).
void main() {
  test('the progress strip starts at zero after every level-up', () {
    final s = ResourceStage();
    for (var stage = 1; stage < 10; stage++) {
      s.totalAccumulated = ResourceStage.thresholdOf(s.stage);
      expect(s.progress, 0.0, reason: 'stage ${s.stage}');
      expect(s.add(s.nextThreshold - s.totalAccumulated), isTrue);
      expect(s.stage, stage + 1);
    }
  });

  test('thresholds of old saves stay the same', () {
    final s = ResourceStage()..stage = 6;
    expect(s.nextThreshold, 19500);
    s.stage = 3;
    expect(s.nextThreshold, 1750);
  });

  test('one big gain can pass two stages', () {
    final s = ResourceStage();
    expect(s.add(800), isTrue);
    expect(s.stage, 3);
  });
}

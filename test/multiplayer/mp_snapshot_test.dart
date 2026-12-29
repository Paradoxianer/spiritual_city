import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/multiplayer/mp_snapshot.dart';

void main() {
  test('a guest gets the city, not the host\'s pastor', () {
    final s = MpSnapshot.forGuest({
      'worldSeed': 7,
      'faith': 80.0,
      'materials': 120.0,
      'playerX': 10.0,
      'playerY': 20.0,
      'cells': {'1,2': {'s': 0.5}},
      'tutorialStep': 'talk',
      'progress': {'insight': 900, 'skills': {}, 'church': {'m': []}, 'christianQuarters': ['0,0']},
    });
    expect(s['worldSeed'], 7);
    expect(s['cells'], isNotEmpty);
    expect(s['playerX'], 10.0);
    expect(s.containsKey('faith'), isFalse);
    expect(s.containsKey('materials'), isFalse);
    expect(s.containsKey('tutorialStep'), isFalse);
    expect(s['tutorialCompleted'], isTrue);
    expect(s['progress'], {'church': {'m': []}, 'christianQuarters': ['0,0']});
  });
}

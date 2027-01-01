/// 🤝 What the other side last knew of the city (multiplayer world sync):
/// only what differs from it goes over the wire.
///
/// The founder keeps what was last sent to the guests; a guest keeps what
/// the founder last sent plus what it already reported – the difference is
/// its own doing.
class MpShadow {
  /// Ground per cell ([cellKey]) and its residuum.
  final Map<int, double> cells = {};
  final Set<int> residuum = {};

  /// People by id: faith, conversations, converted, possessed, delivered.
  final Map<String, NpcSnap> npcs = {};

  /// Buildings by id: faith, conversations, find collected.
  final Map<String, BuildingSnap> buildings = {};

  /// The city's progress, encoded, as last sent.
  String? city;

  static int cellKey(int x, int y) => x * 100000 + y;
  static (int, int) cellOf(int key) {
    final x = (key / 100000).round();
    return (x, key - x * 100000);
  }

  /// Ground changed enough to be worth sending.
  static const double cellStep = 0.01;

  /// Faith changed enough to be worth sending.
  static const double faithStep = 0.5;
}

typedef NpcSnap = ({double faith, int conv, bool converted, bool possessed, bool delivered});
typedef BuildingSnap = ({double faith, int conv, bool found});

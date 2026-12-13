import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../../core/i18n/app_strings.dart';
import '../../game/domain/city_generation/city_layout.dart';
import '../../game/domain/services/city_crossing.dart';
import '../../game/presentation/spirit_world_game.dart';
import '../domain/menu_service.dart';
import '../domain/models/city_size.dart';
import 'widgets/menu_button.dart';

final _random = Random();

/// Difficulty selection screen. Clicking a difficulty card immediately starts
/// the game with the chosen difficulty and the seed entered in the seed field.
class DifficultySelector extends StatefulWidget {
  final MenuService menuService;

  /// 🌉 Over the bridge from a won city (playtest 2026-12-13): the pastor
  /// comes along; the next size and the old difficulty are offered.
  final BridgeCrossing? crossing;

  const DifficultySelector({super.key, required this.menuService, this.crossing});

  @override
  State<DifficultySelector> createState() => _DifficultySelectorState();
}

class _DifficultySelectorState extends State<DifficultySelector> {
  final TextEditingController _seedController = TextEditingController();
  bool _isStarting = false;

  /// The size of the new city (playtest 2026-11-13).
  late CitySize _size = widget.crossing?.next ?? CitySize.standard;

  @override
  void dispose() {
    _seedController.dispose();
    super.dispose();
  }

  /// Returns the seed from the text field, or a random seed if the field is
  /// empty / non-numeric.
  int _resolveSeed() {
    final parsed = int.tryParse(_seedController.text.trim());
    return parsed ?? _random.nextInt(999999999);
  }

  Future<void> _startGame(Difficulty difficulty) async {
    if (_isStarting) return;
    setState(() => _isStarting = true);
    try {
      await widget.menuService.setDifficulty(difficulty);
      final seed = _resolveSeed();
      final now = DateTime.now();
      final crossing = widget.crossing;
      final name = _buildDefaultSaveName(now) + (crossing != null ? ' ${_size.emoji}' : '');
      final save = GameSave(
        id: now.millisecondsSinceEpoch.toString(),
        name: name,
        createdAt: now,
        difficulty: difficulty,
        seed: seed,
        citySize: _size,
        gameState: crossing == null
            ? const {}
            : CityCrossing.startState(crossing.progress,
                schemaVersion: SpiritWorldGame.kSaveDataVersion, worldSeed: seed),
      );
      await widget.menuService.writeSave(save);
      if (mounted) context.go('/game', extra: save);
    } finally {
      if (mounted) setState(() => _isStarting = false);
    }
  }

  static final Map<CitySize, int> _quarters = {};

  /// Neighbourhoods of a city of [size], rounded (the goal of the game).
  static int _quarterCount(CitySize size) => _quarters.putIfAbsent(size, () {
        final n = CityLayout(size).quarters.length;
        return n < 20 ? n : (n / 10).round() * 10;
      });

  /// Generates a human-readable default save name, e.g. "Spiel 17.04.2026".
  String _buildDefaultSaveName(DateTime dt) {
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final prefix = AppStrings.get('game.saveName.prefix');
    return '$prefix $day.$month.${dt.year}';
  }

  InputDecoration _fieldDecoration(String label, IconData icon, {String? hint}) {
    OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: c, width: w),
        );
    return InputDecoration(
      labelText: label,
      labelStyle: TextStyle(color: Colors.blueGrey.shade400, fontSize: 13),
      hintText: hint,
      hintStyle: TextStyle(color: Colors.blueGrey.shade600, fontSize: 13, fontStyle: FontStyle.italic),
      prefixIcon: Icon(icon, color: Colors.blueGrey.shade400, size: 20),
      filled: true,
      fillColor: Colors.blueGrey.shade900,
      border: border(Colors.blueGrey.shade700),
      enabledBorder: border(Colors.blueGrey.shade700),
      focusedBorder: border(Colors.blueGrey.shade400, 1.5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1B2A),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 16),
                  if (widget.crossing != null)
                    const Text('🌉 ➡️ 🏙️', style: TextStyle(fontSize: 34)),
                  Text(
                    AppStrings.get('difficulty.title'),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 22,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(height: 24),
                  // Difficulty cards — clicking one immediately starts the game
                  _DifficultyCard(
                    difficulty: Difficulty.easy,
                    icon: '☁️',
                    onTap: () => _startGame(Difficulty.easy),
                    isLoading: _isStarting,
                    highlighted: widget.crossing?.difficulty == Difficulty.easy,
                  ),
                  const SizedBox(height: 10),
                  _DifficultyCard(
                    difficulty: Difficulty.normal,
                    icon: '⚔️',
                    onTap: () => _startGame(Difficulty.normal),
                    isLoading: _isStarting,
                    highlighted: widget.crossing?.difficulty == Difficulty.normal,
                  ),
                  const SizedBox(height: 10),
                  _DifficultyCard(
                    difficulty: Difficulty.hard,
                    icon: '🔥',
                    onTap: () => _startGame(Difficulty.hard),
                    isLoading: _isStarting,
                    highlighted: widget.crossing?.difficulty == Difficulty.hard,
                  ),
                  const SizedBox(height: 20),
                  // The city: its size and its seed – together they make
                  // the playable city (the goal: everyone in it a Christian).
                  SizedBox(
                    width: 280,
                    child: DropdownButtonFormField<CitySize>(
                      initialValue: _size,
                      isExpanded: true,
                      dropdownColor: Colors.blueGrey.shade900,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: _fieldDecoration(AppStrings.get('citySize.title'), Icons.location_city_outlined),
                      items: [
                        for (final size in CitySize.values)
                          DropdownMenuItem(
                            value: size,
                            child: Text(
                              '${size.emoji} ${AppStrings.get('citySize.${size.name}')} · '
                              '~${_quarterCount(size)} ${AppStrings.get('citySize.quarters')}',
                            ),
                          ),
                      ],
                      onChanged: _isStarting ? null : (s) => setState(() => _size = s ?? _size),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: 280,
                    child: TextField(
                      controller: _seedController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: _fieldDecoration(AppStrings.get('difficulty.seed'), Icons.casino_outlined,
                          hint: AppStrings.get('difficulty.seed.hint')),
                    ),
                  ),
                  const SizedBox(height: 32),
                  MenuButton(
                    icon: Icons.arrow_back,
                    label: AppStrings.get('difficulty.back'),
                    onPressed: _isStarting ? null : () => context.go('/menu'),
                    color: Colors.blueGrey.shade300,
                  ),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DifficultyCard extends StatelessWidget {
  final Difficulty difficulty;
  final String icon;
  final VoidCallback onTap;
  final bool isLoading;

  /// The difficulty played so far (🌉 over the bridge).
  final bool highlighted;

  const _DifficultyCard({
    required this.difficulty,
    required this.icon,
    required this.onTap,
    required this.isLoading,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final label = switch (difficulty) {
      Difficulty.easy => AppStrings.get('difficulty.easy'),
      Difficulty.normal => AppStrings.get('difficulty.normal'),
      Difficulty.hard => AppStrings.get('difficulty.hard'),
    };
    final desc = switch (difficulty) {
      Difficulty.easy => AppStrings.get('difficulty.easy.desc'),
      Difficulty.normal => AppStrings.get('difficulty.normal.desc'),
      Difficulty.hard => AppStrings.get('difficulty.hard.desc'),
    };

    return GestureDetector(
      // behavior: HitTestBehavior.opaque ensures the widget always participates
      // in hit testing on iOS Safari / WebKit, where a GestureDetector with a
      // null onTap may silently ignore touch events (pointer-events issue).
      behavior: HitTestBehavior.opaque,
      onTap: isLoading ? () {} : onTap,
      child: Container(
        width: 280,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.blueGrey.shade900.withAlpha(220),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: highlighted ? Colors.amber : Colors.blueGrey.shade700,
            width: highlighted ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Text(icon, style: const TextStyle(fontSize: 26)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    desc,
                    style: TextStyle(
                      color: Colors.blueGrey.shade400,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.play_arrow,
              color: Colors.blueGrey.shade400,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}

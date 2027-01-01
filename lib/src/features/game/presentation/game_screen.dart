import 'dart:async';
import 'dart:ui' as ui;
import 'dart:math' show atan2, cos, pi, Random, sin;
import 'package:flame/game.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../../core/audio/game_sound.dart';
import '../../../core/di/service_locator.dart';
import '../../../core/i18n/bible_ref.dart';
import '../../../core/i18n/narrator.dart';
import '../../../core/i18n/app_language.dart';
import '../../../core/i18n/app_strings.dart';
import '../../../features/menu/domain/menu_service.dart';
import '../domain/services/combat_abilities.dart';
import '../domain/services/spirit_waves.dart';
import '../domain/services/city_crossing.dart';
import '../domain/models/skills.dart';
import '../domain/actions/building_actions.dart';
import '../domain/actions/game_action.dart';
import '../domain/actions/npc_actions.dart';
import '../domain/actions/resource.dart';
import '../domain/help/help_content.dart';
import '../domain/help/life_texts.dart';
import '../domain/help/mission_texts.dart';
import '../domain/help/near_texts.dart';
import '../domain/help/lesson_texts.dart';
import '../domain/models/mission_model.dart';
import '../domain/models/base_interactable_entity.dart';
import '../domain/city_generation/city_layout.dart';
import '../domain/city_generation/city_overview.dart';
import '../domain/models/building_model.dart';
import '../domain/models/cell_object.dart';
import '../domain/models/daemon_kind.dart';
import '../domain/models/discipleship.dart';
import '../domain/models/game_keymap.dart';
import '../domain/models/npc_backstory.dart';
import '../domain/models/npc_model.dart';
import '../domain/models/npc_reaction.dart';
import '../domain/models/prayer_combat.dart';
import '../domain/models/quarter.dart';
import '../domain/services/faith_calculator_service.dart';
import '../domain/services/learning_service.dart';
import '../domain/services/tutorial_service.dart';
import '../presentation/components/building_component.dart';
import 'components/cell_component.dart';
import 'components/daemon_component.dart';
import 'components/npc_component.dart';
import 'components/stronghold_component.dart';
import 'share_progress.dart';
import 'spirit_world_game.dart';
import 'widgets/action_button.dart';
import 'widgets/overlay_shell.dart';
import '../../multiplayer/mp_dialogs.dart';

part 'hud/hud.dart';
part 'hud/minimap.dart';
part 'overlays/building_interior.dart';
part 'overlays/celebration.dart';
part 'overlays/church.dart';
part 'overlays/help.dart';
part 'overlays/city_map.dart';
part 'overlays/lesson.dart';
part 'overlays/look.dart';
part 'overlays/missions.dart';
part 'overlays/npc_dialog.dart';
part 'overlays/disciple.dart';
part 'overlays/edge_glow.dart';
part 'overlays/narrator.dart';
part 'overlays/pause.dart';
part 'overlays/shared.dart';
part 'overlays/tutorial.dart';
part 'overlays/upgrades.dart';
part 'overlays/win.dart';

class GameScreen extends StatefulWidget {
  final Difficulty difficulty;

  /// The save slot associated with this session.  Non-null for both new and
  /// loaded games (a fresh save is created before the screen is pushed).
  final GameSave? gameSave;

  const GameScreen({
    super.key,
    this.difficulty = Difficulty.normal,
    this.gameSave,
  });

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> with WidgetsBindingObserver {
  late final SpiritWorldGame _game;
  bool _isSaving = false;

  /// What sharing photographs: the game with its HUD.
  final GlobalKey _shotKey = GlobalKey();

  /// Autosave (playtest 2026-10-19: closing the app or an update lost
  /// everything since the last manual 💾): every minute and whenever the
  /// app leaves the foreground. Writing the save takes a moment, so the
  /// minute's save waits until the player stands still (walking stuttered,
  /// playtest 2026-10-21) – at the latest after three minutes.
  Timer? _autosaveTimer;
  bool _autoSaving = false;
  final Stopwatch _sinceAutosave = Stopwatch()..start();
  static const _autosaveCheck = Duration(seconds: 5);
  static const _autosaveInterval = Duration(seconds: 60);
  static const _autosaveLatest = Duration(minutes: 3);

  void _maybeAutoSave() {
    final due = _sinceAutosave.elapsed;
    if (due < _autosaveInterval) return;
    final walking = _game.isWorldReady.value && !_game.player.moveInput.isZero();
    if (walking && due < _autosaveLatest) return;
    _autoSave();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Full screen while playing: the system bars stay hidden until swiped
    // in, so they cannot swallow taps on the HUD (#190).
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _game = SpiritWorldGame(
      difficulty: widget.difficulty,
      gameSave: widget.gameSave,
      pastor: getIt<MenuService>().pastor,
    );
    _game.bridgeCrossed.addListener(_crossBridge);
    // Seed the tutorial-completed flag from global app settings so that a
    // fresh save doesn't re-show the tutorial if the player has already
    // finished it in a previous session.
    if (getIt<MenuService>().isTutorialCompleted) {
      _game.tutorialService.isTutorialCompleted = true;
    }
    _autosaveTimer = Timer.periodic(_autosaveCheck, (_) => _maybeAutoSave());
  }

  /// Saves quietly in the background; skipped until the world is loaded
  /// (an empty world must never overwrite a real save).
  Future<void> _autoSave() async {
    final save = _game.gameSave;
    if (save == null || _autoSaving || _isSaving || !_game.isWorldReady.value) return;
    _autoSaving = true;
    _sinceAutosave.reset();
    try {
      await getIt<MenuService>().updateSaveState(save.id, _game.captureGameState());
    } catch (_) {
      // Next tick tries again; a manual 💾 still works.
    } finally {
      _autoSaving = false;
    }
  }

  @override
  void dispose() {
    _game.bridgeCrossed.removeListener(_crossBridge);
    WidgetsBinding.instance.removeObserver(this);
    _autosaveTimer?.cancel();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    GameAmbience.stop();
    super.dispose();
  }

  /// No background sound while the app is not in front; the game sets it
  /// again on its next tick.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) GameAmbience.stop();
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _autoSave();
    }
  }

  /// 🌉 Over the bridge (playtest 2026-12-13): the won city is saved, then
  /// the choice of the next one – the pastor comes along.
  Future<void> _crossBridge() async {
    if (!_game.bridgeCrossed.value) return;
    final save = _game.gameSave;
    if (save != null) {
      try {
        await getIt<MenuService>().updateSaveState(save.id, _game.captureGameState());
      } catch (_) {
        // The bridge still leads on; the city was autosaved before.
      }
    }
    if (!mounted) return;
    context.go('/difficulty',
        extra: BridgeCrossing(
          progress: _game.progress.toJson(),
          from: CityLayout.current.size,
          difficulty: _game.difficulty,
        ));
  }

  /// Captures the current game state, persists it to Hive and returns to the
  /// main menu.  Used by the pause menu's "Save & Quit".
  Future<void> _saveAndQuit() async {
    final save = _game.gameSave;
    if (save == null) {
      if (mounted) context.go('/menu');
      return;
    }
    setState(() => _isSaving = true);
    try {
      final state = _game.captureGameState();
      await getIt<MenuService>().updateSaveState(save.id, state);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
        context.go('/menu');
      }
    }
  }

  /// Share a picture of the city and the progress. The pause menu closes
  /// first so it is not in the picture.
  Future<void> _share() async {
    _game.closePauseMenu();
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final size = MediaQuery.sizeOf(context);
    try {
      await ShareProgress.share(_game, shot: _shotKey,
          origin: Rect.fromCenter(center: size.center(Offset.zero), width: 1, height: 1));
    } catch (_) {
      // No share sheet (e.g. an old browser): nothing to do.
    }
  }

  /// Captures and persists the current game state without leaving the game.
  /// Used by the pause menu's "Save" button.
  Future<void> _saveOnly() async {
    final save = _game.gameSave;
    if (save == null) return;
    setState(() => _isSaving = true);
    try {
      final state = _game.captureGameState();
      await getIt<MenuService>().updateSaveState(save.id, state);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// Insets the HUD buttons keep clear of: system bars, notch and the
  /// gesture zones (back swipe at the sides, home swipe at the bottom).
  void _syncSafeInsets(BuildContext context) {
    final mq = MediaQuery.of(context);
    final v = mq.viewPadding, g = mq.systemGestureInsets;
    final insets = EdgeInsets.fromLTRB(
      v.left > g.left ? v.left : g.left,
      0,
      v.right > g.right ? v.right : g.right,
      v.bottom > g.bottom ? v.bottom : g.bottom,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _game.setSafeInsets(insets));
  }

  @override
  Widget build(BuildContext context) {
    _syncSafeInsets(context);
    return PopScope(
      // There is nothing to pop – /game replaces the router stack – so the
      // Android/desktop back gesture must never be allowed to fall through
      // to the OS (which would silently kill the app with unsaved progress,
      // Issue #162).  It is routed into the game's own escape handling
      // instead, which closes overlays first and opens the pause menu.
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _game.handleEscape();
      },
      child: Scaffold(
        body: RepaintBoundary(
        key: _shotKey,
        child: Stack(
        children: [
          GameWidget(
            game: _game,
            overlayBuilderMap: {
              'DialogOverlay': (context, game) => DialogOverlay(game: _game),
              'BuildingInteriorOverlay': (context, game) =>
                  BuildingInteriorOverlay(game: _game),
              'UpgradeOverlay': (context, game) => UpgradeOverlay(game: _game),
              'LookOverlay': (context, game) => LookOverlay(game: _game),
              'MissionBoardOverlay': (context, game) =>
                  MissionBoardOverlay(game: _game),
              'LessonOverlay': (context, game) => LessonOverlay(game: _game),
              'ChurchOverlay': (context, game) => ChurchOverlay(game: _game),
              'PauseMenuOverlay': (context, game) => PauseMenuOverlay(
                    game: _game,
                    isSaving: _isSaving,
                    onSave: _saveOnly,
                    onShare: _share,
                    onSaveAndQuit: _saveAndQuit,
                  ),
            },
          ),
          // Red edge: pulses with low ❤️ or 🍞, flares when a daemon strikes.
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) =>
                isReady ? _EdgeGlow(game: _game) : const SizedBox.shrink(),
          ),
          // Loading overlay – shown until the world is ready
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (isReady) return const SizedBox.shrink();
              return const _LoadingOverlay();
            },
          ),
          // 🤝 Shared city: the room code, for friends to join.
          ValueListenableBuilder<String?>(
            valueListenable: _game.mpCode,
            builder: (context, code, _) => code == null
                ? const SizedBox.shrink()
                : Positioned(
                    top: 4,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      child: Center(
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text('🤝 $code',
                                style: const TextStyle(color: Colors.white70, fontSize: 12, letterSpacing: 2)),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          // Pause button – the single entry point for Help, Save and
          // Save & Quit (Issue #162 / #174).  Replaces the former separate
          // "X" (save & quit) and "?" (help) buttons, which overlapped the
          // combat HUD buttons in the same corner.
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return Positioned(
                top: 12,
                right: 12,
                child: SafeArea(
                  child: IconButton(
                    onPressed: _isSaving ? null : _game.openPauseMenu,
                    tooltip: AppStrings.get('game.pause.button'),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white70,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.pause),
                  ),
                ),
              );
            },
          ),
          // Minimap – top right, below the pause button.
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              // Same SafeArea as the pause button: on phones with a camera
              // cutout a fixed offset slid the map over the button.
              return Positioned(
                top: 12,
                right: 12,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 56),
                    child: _Minimap(game: _game),
                  ),
                ),
              );
            },
          ),
          // Resource HUD + Pastorhouse compass – combined in a single Positioned
          // column so the compass is always rendered directly below the resource
          // bars, regardless of how tall the bar panel happens to be.
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return Positioned(
                top: 0,
                left: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6, left: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ResourceHud(gameRef: _game),
                        _WaveHud(game: _game),
                        _PastorhouseHud(game: _game),
                        _TrackedMissionHud(game: _game),
                        _LessonChip(game: _game),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          // Street-name label – persistent top-center
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return _StreetLabel(game: _game);
            },
          ),
          // Loot pickup toast – briefly shown when a material package is collected
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return _LootToast(game: _game);
            },
          ),
          // Mission complete toast – briefly shown when a mission is completed.
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return _MissionCompleteToast(game: _game);
            },
          ),
          // Faint overlay – full-screen blackout during faint animation
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return _FaintOverlay(game: _game);
            },
          ),
          // Wakeup toast – shown after recovering from a faint
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return _WakeupToast(game: _game);
            },
          ),
          // Saving overlay – centered indicator shown while persisting to Hive.
          if (_isSaving)
            Container(
              color: Colors.black45,
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.save, size: 48, color: Colors.white70),
                    SizedBox(height: 16),
                    CircularProgressIndicator(
                      color: Colors.white70,
                      strokeWidth: 2,
                    ),
                  ],
                ),
              ),
            ),
          // Inside a building: its bar above the HUD.
          ValueListenableBuilder<bool>(
            valueListenable: _game.interiorActive,
            builder: (context, inside, _) =>
                inside ? InteriorHud(game: _game) : const SizedBox.shrink(),
          ),
          // City map – above the HUD so nothing covers it.
          ValueListenableBuilder<bool>(
            valueListenable: _game.cityMapOpen,
            builder: (context, open, _) =>
                open ? CityMapOverlay(game: _game) : const SizedBox.shrink(),
          ),
          // Tutorial overlay – shown for new players until tutorial is complete.
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return _TutorialChip(game: _game);
            },
          ),
          // Win screen – shown when the player has converted all NPCs and
          // liberated all loaded city cells.
          ValueListenableBuilder<bool>(
            valueListenable: _game.isWorldReady,
            builder: (context, isReady, _) {
              if (!isReady) return const SizedBox.shrink();
              return _WinScreenOverlay(game: _game);
            },
          ),
          // A neighbourhood prayed free 🎉 – under the narrator, who
          // congratulates.
          ValueListenableBuilder<QuarterCelebration?>(
            valueListenable: _game.quarterCelebration,
            builder: (context, c, _) => c == null
                ? const SizedBox.shrink()
                : _QuarterCelebrationOverlay(key: ValueKey(c.quarter), game: _game),
          ),
          // The narrator's speech bubble – the only text in the game screen.
          ValueListenableBuilder<bool>(
            valueListenable: TextMode.enabled,
            builder: (context, on, _) => !on
                ? ValueListenableBuilder<bool>(
                    // The handle only in the game itself, not over the loading screen.
                    valueListenable: _game.isWorldReady,
                    builder: (context, ready, _) => ready ? const _NarratorHandle() : const SizedBox.shrink(),
                  )
                : ValueListenableBuilder<NarratorLine?>(
                    valueListenable: Narrator.current,
                    builder: (context, line, _) => line == null
                        ? const SizedBox.shrink()
                        : _NarratorBubble(key: ValueKey(line.key), line: line),
                  ),
          ),
          // ❓ Help – topmost, so no HUD element covers it.
          ValueListenableBuilder<bool>(
            valueListenable: _game.helpOpen,
            builder: (context, open, _) => open ? HelpOverlay(game: _game) : const SizedBox.shrink(),
          ),
        ],
        ),
        ),
      ),
    );
  }
}

/// Animated spiritual loading screen shown while the city generates.
class _LoadingOverlay extends StatefulWidget {
  const _LoadingOverlay();

  @override
  State<_LoadingOverlay> createState() => _LoadingOverlayState();
}

class _LoadingOverlayState extends State<_LoadingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// Loading verses (localised: Luther 1912 / KJV wording).
  static List<String> get _verses => [
        for (var i = 1; i <= 5; i++) AppStrings.get('loading.verse$i'),
      ];

  int _verseIndex = 0;
  Timer? _verseTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    // Cycle through Bible verses every 2.5 s – use a cancellable Timer
    _verseTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      if (mounted) {
        setState(() => _verseIndex = (_verseIndex + 1) % _verses.length);
      }
    });
  }

  @override
  void dispose() {
    _verseTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final pulse = _controller.value;
        return Container(
          color: Colors.black,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Pulsing cross / spiritual symbol
                Opacity(
                  opacity: 0.5 + pulse * 0.5,
                  child: Text(
                    '✝',
                    style: TextStyle(
                      fontSize: 64 + pulse * 12,
                      color: Colors.amber,
                      shadows: [
                        Shadow(
                          color: Colors.amber.withValues(alpha: 0.6),
                          blurRadius: 20 + pulse * 20,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                const Text(
                  'SPIRITUAL CITY',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 4,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '🏙️ … ☀️',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 32),
                // Glowing progress dots
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(3, (i) {
                    final dotPhase = (pulse + i / 3) % 1.0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.purpleAccent.withValues(
                            alpha: 0.3 + dotPhase * 0.7,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.purpleAccent.withValues(alpha: dotPhase * 0.5),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 28),
                // Bible verse
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 600),
                  child: Text(
                    _verses[_verseIndex],
                    key: ValueKey(_verseIndex),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.5),
                      fontSize: 12,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

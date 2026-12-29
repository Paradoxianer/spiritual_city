/// 🤝 The city as a guest receives it on joining: the host's save state
/// without anything personal (❤️🍞🙏📦, level, skills, tutorial …) – the
/// guest starts as a fresh pastor in the shared city, next to the host.
abstract final class MpSnapshot {
  /// Keys of the save that belong to the city, not to the pastor.
  static const cityKeys = {
    'schemaVersion', 'worldSeed', 'playerX', 'playerY',
    'cells', 'npcs', 'buildings', 'loot', 'worldDay', 'chunkDays',
  };

  /// Keys inside `progress` that belong to the city.
  static const cityProgressKeys = {
    'awakened', 'celebrated', 'christianQuarters', 'cityPrayedFree', 'church',
  };

  static Map<String, dynamic> forGuest(Map<String, dynamic> hostState) {
    final progress = (hostState['progress'] as Map?)?.cast<String, dynamic>() ?? const {};
    return {
      for (final e in hostState.entries)
        if (cityKeys.contains(e.key)) e.key: e.value,
      'tutorialCompleted': true,
      'progress': {
        for (final e in progress.entries)
          if (cityProgressKeys.contains(e.key)) e.key: e.value,
      },
    };
  }
}

/// Motion (Control Center), for every animation in Korie: Full; Reduced (shorter, smaller
/// movements); Off (changes are instant). Set from the store at start.
class Motion {
  static int level = 0;
  static const names = ['Full', 'Reduced', 'Off'];

  /// An animation's length under the setting.
  static Duration d(Duration full) => switch (level) {
    2 => Duration.zero,
    1 => full * 0.6,
    _ => full,
  };

  /// A movement's distance (or how much something grows) under the setting.
  static double dist(double full) => switch (level) {
    2 => 0,
    1 => full / 2,
    _ => full,
  };
}

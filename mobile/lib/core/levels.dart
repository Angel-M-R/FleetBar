/// Classification follows the displayed precision. E.g. 89.7% is shown as 90%.
/// Keep these thresholds equal to ReadingLevel.swift in the Mac app.
enum ReadingLevel {
  missing('Sin datos'),
  normal('Normal'),
  elevated('Atención'),
  high('Alerta'),
  critical('Nivel crítico');

  const ReadingLevel(this.label);
  final String label;

  bool get needsAttention => index > normal.index;

  static ReadingLevel _from(double? value, int elevated, int high, int critical) {
    if (value == null) return missing;
    final shown = value.round();
    if (shown >= critical) return ReadingLevel.critical;
    if (shown >= high) return ReadingLevel.high;
    return shown >= elevated ? ReadingLevel.elevated : normal;
  }

  static ReadingLevel utilization(double? percent) => _from(percent, 70, 80, 90);
  static ReadingLevel temperature(double? celsius) => _from(celsius, 75, 85, 95);

  static ReadingLevel freeSpace(double? gib) {
    if (gib == null || !gib.isFinite || gib < 0) return missing;
    final shown = double.parse(gib.toStringAsFixed(1));
    if (shown <= 20) return critical;
    if (shown <= 30) return high;
    return shown <= 50 ? elevated : normal;
  }
}

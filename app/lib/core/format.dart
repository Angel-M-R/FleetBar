import 'readings.dart';

const missing = '—';

/// Up to [digits] decimals with a Spanish decimal comma, without trailing zeros.
String number(double value, {int digits = 1}) {
  var text = value.toStringAsFixed(digits);
  if (text.contains('.')) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  return text.replaceFirst('.', ',');
}

String percent(double? value) {
  if (value == null) return missing;
  return value > 0 && value < 1 ? '<1%' : '${value.round()}%';
}

String degrees(double? value) => value == null ? missing : '${value.round()} °C';

String space(double? gib) {
  if (gib == null) return missing;
  return gib >= 1024 ? '${number(gib / 1024, digits: 2)} TiB' : '${number(gib)} GiB';
}

String freeSpace(double? gib) =>
    gib == null ? missing : '${space(gib)} ${gib == 1 || gib == 1024 ? 'libre' : 'libres'}';

String usedSpace(DiskUsage usage) {
  final tib = usage.usedGiB >= 1024;
  String show(double gib) => number(tib ? gib / 1024 : gib, digits: tib ? 2 : 1);
  return '${show(usage.usedGiB)} de ${show(usage.totalGiB)} ${tib ? 'TiB' : 'GiB'} usados';
}

String diskPercent(DiskUsage usage) {
  final value = usage.percent;
  return value >= 99.5 && value < 100 ? '>99%' : percent(value);
}

String rate(double? bytes) {
  if (bytes == null || !bytes.isFinite || bytes < 0) return missing;
  const units = ['B/s', 'kB/s', 'MB/s', 'GB/s', 'TB/s'];
  var value = bytes;
  var unit = 0;
  while (value >= 999.5 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return '${number(value, digits: unit == 0 || value >= 100 ? 0 : 1)} ${units[unit]}';
}

String latency(double? ms) => ms == null ? missing : '${number(ms, digits: ms < 100 ? 1 : 0)} ms';

String loss(double? value) => value == null ? missing : '${number(value)}%';

String processCpu(double value) => value > 0 && value < 0.1 ? '<0,1%' : '${number(value)}%';

String processMemory(int bytes) {
  const mib = 1 << 20, gib = 1 << 30;
  if (bytes == 0) return '0 B';
  if (bytes < mib) return '<1 MiB';
  return bytes < gib ? '${number(bytes / mib, digits: 0)} MiB' : space(bytes / gib);
}

String elapsed(DateTime since, DateTime now) {
  final time = now.difference(since);
  if (time.isNegative) return 'hace 0 s';
  if (time.inMinutes == 0) return 'hace ${time.inSeconds} s';
  if (time.inHours == 0) return 'hace ${time.inMinutes} min';
  return time.inDays == 0 ? 'hace ${time.inHours} h' : 'hace ${time.inDays} d';
}

String clock(DateTime time) {
  final local = time.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}

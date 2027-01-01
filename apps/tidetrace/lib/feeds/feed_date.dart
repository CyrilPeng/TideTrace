import '../core/values.dart' show parseTime;

final _mailDate = RegExp(
  r'^(?:(?:mon|tue|wed|thu|fri|sat|sun),?\s+)?(\d{1,2})\s+'
  r'([a-z]{3})\s+(\d{4}|\d{2})\s+([01]?\d|2[0-3]):([0-5]\d)(?::([0-5]\d))?\s+'
  r'([+-](?:[01]\d|2[0-3]):?[0-5]\d|[a-z]{1,3})(?:\s*\([^()]*\))?$',
);
const _months = [
  'jan',
  'feb',
  'mar',
  'apr',
  'may',
  'jun',
  'jul',
  'aug',
  'sep',
  'oct',
  'nov',
  'dec',
];
const _zones = {
  'ut': 0,
  'gmt': 0,
  'utc': 0,
  'z': 0,
  'est': -5,
  'edt': -4,
  'cst': -6,
  'cdt': -5,
  'mst': -7,
  'mdt': -6,
  'pst': -8,
  'pdt': -7,
};

DateTime? feedDate(String value) {
  if (value.isEmpty || value.length > 128) return null;
  final iso = parseTime(value);
  if (iso != null) return iso;
  final match = _mailDate.firstMatch(value.toLowerCase());
  if (match == null) return null;
  final day = int.parse(match[1]!);
  final month = _months.indexOf(match[2]!) + 1;
  var year = int.parse(match[3]!);
  if (match[3]!.length == 2) year += year < 50 ? 2000 : 1900;
  if (month == 0 || day < 1 || day > DateTime.utc(year, month + 1, 0).day) {
    return null;
  }
  final zone = match[7]!.replaceAll(':', '');
  final int minutes;
  if (zone.startsWith('+') || zone.startsWith('-')) {
    final offset =
        int.parse(zone.substring(1, 3)) * 60 + int.parse(zone.substring(3));
    minutes = zone.startsWith('-') ? -offset : offset;
  } else {
    final offset = _zones[zone];
    if (offset == null) return null;
    minutes = offset * 60;
  }
  return DateTime.utc(
    year,
    month,
    day,
    int.parse(match[4]!),
    int.parse(match[5]!),
    int.parse(match[6] ?? '0'),
  ).subtract(Duration(minutes: minutes));
}

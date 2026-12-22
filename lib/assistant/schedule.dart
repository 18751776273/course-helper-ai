import '../models/course.dart';

const defaultAliases =
    '口腔=口腔科学\n眼科=眼科学\n内科=内科学\n内科学=内科学\n外科学=外科学\n全科=全科医学\n心理=医学心理学\n妇产科学=妇产科学\n儿科学=儿科学\n传染病学=传染病学';
const defaultTerm = '2026-09-07';

class LessonWindow {
  final DateTime start, end;
  final String name;
  LessonWindow(this.name, this.start, this.end);
  bool matches(Course course, DateTime now) {
    if (now.isBefore(start) ||
        now.isAfter(end) ||
        (course.lessonId ?? '').isEmpty) {
      return false;
    }
    final label = course.name.replaceAll(
      RegExp(r'[\s\u200b-\u200d\ufeff]'),
      '',
    );
    return name == label ||
        ['-', '－', '—', '（', '('].any((s) => label.startsWith(name + s));
  }
}

Iterable<List<String>> _rows(String csv) sync* {
  final row = <String>[];
  var quoted = false;
  var field = '';
  for (int i = 0; i < csv.length; i++) {
    final c = csv[i];
    if (c == '"') {
      if (quoted && i + 1 < csv.length && csv[i + 1] == '"') {
        field += '"';
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (!quoted && (c == ',' || c == '\n')) {
      row.add(field.trim());
      field = '';
      if (c == '\n') {
        yield List.of(row);
        row.clear();
      }
    } else {
      field += c;
    }
  }
  if (quoted) throw const FormatException('CSV 引号不匹配');
  if (row.isNotEmpty || field.isNotEmpty) yield [...row, field.trim()];
}

List<LessonWindow> parseSchedule(String csv, String term, String aliases) {
  final date = DateTime.tryParse(term);
  if (date == null ||
      date.weekday != 1 ||
      date.toIso8601String().split('T').first != term) {
    throw const FormatException('开学日期须为周一，格式为 YYYY-MM-DD');
  }
  final names = <String, String>{};
  for (final line in aliases.split('\n').where((l) => l.trim().isNotEmpty)) {
    final parts = line.split('=').map((v) => v.trim()).toList();
    if (parts.length != 2 || parts.contains('')) {
      throw const FormatException('别名格式为 简称=课程名');
    }
    names[parts.first] = parts.last.replaceAll(RegExp(r'\s'), '');
  }
  const times = [480, 530, 580, 630, 680, 840, 890, 940, 990];
  final lessons = <LessonWindow>[];
  for (final row in _rows(csv.replaceFirst('\ufeff', ''))) {
    if (row.length < 2 ||
        !RegExp(r'^\d{1,2}$').hasMatch(row[0]) ||
        !RegExp(r'^\d\d\.\d\d-').hasMatch(row[1])) {
      continue;
    }
    if (row.length != 52) throw FormatException('第${row[0]}周应有 52 列');
    for (var day = 0; day < 5; day++) {
      final monday = date.add(
        Duration(days: (int.parse(row[0]) - 1) * 7 + day),
      );
      final cells = row.sublist(2 + 10 * day, 12 + 10 * day);
      for (var i = 0; i < times.length;) {
        final raw = cells[i];
        var end = i + 1;
        while (end < times.length && end != 5 && cells[end] == '~') {
          end++;
        }
        final name = names[raw];
        if (name != null && !RegExp(r'节|校运会|元旦|△|见习|技能|考$').hasMatch(raw)) {
          lessons.add(
            LessonWindow(
              name,
              monday.add(Duration(minutes: times[i] + 10)),
              monday.add(Duration(minutes: times[end - 1] + 30)),
            ),
          );
        }
        i = end;
      }
    }
  }
  if (csv.isNotEmpty && lessons.isEmpty) {
    throw const FormatException('未匹配课程，请检查课表格式和别名');
  }
  return lessons;
}

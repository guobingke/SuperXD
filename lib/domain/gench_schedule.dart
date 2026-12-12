import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:superxd/domain/campus_gateway.dart';
import 'package:superxd/domain/schedule_edit.dart';
import 'package:superxd/domain/schedule_store.dart';
import 'package:superxd/domain/week.dart';

// 工作台「我的课表」：只接受带明确星期列的单元格，不从纯文本猜空列。
class GenchSchedule {
  const GenchSchedule._(this.term, this.start, this.courses, this.warnings);
  final List<String> warnings;
  final TermRef term;
  final String start;
  final List<CourseRecord> courses;
  List<BellPeriod> get bells => _bells;

  static GenchSchedule parse(String input) {
    if (input.length > 256 * 1024) throw const FormatException('课表内容过长');
    final Object? data;
    try {
      data = jsonDecode(input);
    } on FormatException {
      throw const FormatException('请粘贴建桥课表助手生成的完整内容');
    }
    if (data is! Map || data['start'] is! String || data['cells'] is! List) {
      throw const FormatException('缺少开学日期或课表');
    }
    final start = data['start'] as String;
    final date = parseIsoDate(start);
    if (date.year < 2000 ||
        date.year > 2100 ||
        date.weekday != DateTime.monday) {
      throw const FormatException('请核对开学日期');
    }
    final autumn = date.month >= 8;
    final year = autumn ? date.year : date.year - 1;
    final term = TermRef(
      xn: '$year',
      xq: autumn ? '0' : '1',
      label: '$year-${year + 1}学年第${autumn ? '一' : '二'}学期',
    );
    final cells = data['cells'] as List;
    if (cells.isEmpty || cells.length > 98) {
      throw const FormatException('未找到完整的周课表');
    }
    final warnings = <String>{};
    final courses = <(String, String, String), List<_DisplayedMeeting>>{};
    for (final (index, cell) in cells.indexed) {
      if (cell case {'day': final int day, 'text': final String text}
          when day >= 1 && day <= 7 && text.length <= 16384) {
        _readCell(courses, day, text, index);
      } else {
        throw const FormatException('无法确认星期列或课程内容');
      }
    }
    final result = [
      for (final entry in courses.entries)
        CourseRecord(
          courseCode: '',
          courseName: entry.key.$1,
          sectionId: entry.key.$2,
          teacherName: entry.key.$3,
          credit: null,
          meetings: List.unmodifiable(_mergeMeetings(entry.value, warnings)),
          localId: sha256
              .convert(
                utf8.encode(
                  jsonEncode([entry.key.$1, entry.key.$2, entry.key.$3]),
                ),
              )
              .toString(),
        ),
    ];
    try {
      validateSchedule(result);
    } on ScheduleValidation catch (e) {
      throw FormatException(e.message);
    }
    return GenchSchedule._(
      term,
      start,
      List.unmodifiable(result),
      List.unmodifiable(warnings),
    );
  }
}

// 例：「(3,7~17(单)周) (1-2节 8:20-9:50) 临港校区 三教106 任课教师」。
// 先按周次/节次定位，遇到无法识别的课块整份退回，不静默丢课。
final _slot = RegExp(
  r'\(([0-9,~\-()单双 \t]+)周\)\s*\((\d{1,2})(?:[-~](\d{1,2}))?节(?:\s*(\d{1,2}:\d\d)\s*[-~]\s*(\d{1,2}:\d\d))?\)',
);
final _heading = RegExp(r'(?:^|\n)([^\n]{1,200}?)\s+([a-zA-Z0-9_-]{1,32})\s*$');

typedef _DisplayedMeeting = ({
  int cell,
  int first,
  int last,
  CourseMeeting meeting,
  String? warning,
});

void _readCell(
  Map<(String, String, String), List<_DisplayedMeeting>> courses,
  int day,
  String raw,
  int cell,
) {
  final text = raw.replaceAll('\r', '\n').replaceAll('\u00a0', ' ').trim();
  final normalized = text
      .replaceAll('（', '(')
      .replaceAll('）', ')')
      .replaceAll('，', ',')
      .replaceAll('～', '~')
      .replaceAll('：', ':')
      .replaceAll('–', '-');
  final slots = _slot.allMatches(normalized).toList();
  if (slots.isEmpty ||
      slots.length != RegExp(r'周\)\s*\(').allMatches(normalized).length ||
      slots.length !=
          RegExp(r'节\s*(?:[0-9]{1,2}:|\))').allMatches(normalized).length) {
    throw FormatException('星期$day 有无法识别的课，请检查周次和节次');
  }
  // 同一格内紧邻的多行时段共用上一条课名、教学班号；遇到新标题必须重新识别。
  RegExpMatch? header;
  var heading = text.substring(0, slots.first.start).trim();
  for (final (index, slot) in slots.indexed) {
    if (heading.isNotEmpty) header = _heading.firstMatch(heading);
    if (header == null) throw FormatException('星期$day 缺少课程名或教学班编号');
    final first = int.parse(slot[2]!);
    final last = int.parse(slot[3] ?? slot[2]!);
    final (start, end, warning) = _periods(slot, header[1]!, first, last);
    final limit = index + 1 < slots.length
        ? slots[index + 1].start
        : text.length;
    final lines = text.substring(slot.end, limit).trim().split('\n');
    heading = lines.skip(1).join('\n').trim();
    final tail = lines.first.trim();
    final parts = tail.split(RegExp(r'\s+'));
    final teacher = parts.length > 1 ? parts.last : '';
    final place = parts
        .take(parts.length - (teacher.isEmpty ? 0 : 1))
        .join(' ');
    final key = (header[1]!.trim(), header[2]!, teacher);
    courses.putIfAbsent(key, () => []).add((
      cell: cell,
      first: first,
      last: last,
      warning: warning,
      meeting: CourseMeeting(
        weekday: day,
        periodStart: start,
        periodEnd: end,
        place: place,
        weeks: _weeks(slot[1]!),
      ),
    ));
  }
}

// 只有同一教学班、教师、星期、地点、周次和完整时间的不同格，且节次恰好拼成
// 该时间段，才是同一堂课的分段展示。普通重复、重叠及缺段仍视作错误。
List<CourseMeeting> _mergeMeetings(
  List<_DisplayedMeeting> rows,
  Set<String> warnings,
) {
  final groups = <(String, String), List<_DisplayedMeeting>>{};
  for (final row in rows) {
    final key = (meetingKey(row.meeting), row.meeting.weeks.join(','));
    groups.putIfAbsent(key, () => []).add(row);
  }
  final result = <CourseMeeting>[];
  for (final group in groups.values) {
    final meeting = group.first.meeting;
    if (group.length == 1) {
      if (group.single.warning case final warning?) warnings.add(warning);
    } else {
      final sorted = group.toList()..sort((a, b) => a.first.compareTo(b.first));
      final seen = <int>{};
      var next = meeting.periodStart;
      for (final row in sorted) {
        if (!seen.add(row.cell) || row.first != next) {
          throw const FormatException('同一课程存在重复或错位的上课时段');
        }
        next = row.last + 1;
      }
      if (next != meeting.periodEnd + 1) throw const FormatException('课程分段不完整');
    }
    result.add(meeting);
  }
  return result;
}

// 实验课可能写作 5–6 节但实际到 15:15。仅在起止时间都能对齐校方作息时调整。
(int, int, String?) _periods(
  RegExpMatch slot,
  String name,
  int first,
  int last,
) {
  if (first < 1 || first > last || last > _bells.length) {
    throw const FormatException('请核对建桥课表节次');
  }
  if (slot[4] == null) return (first, last, null);
  final start = slot[4]!.padLeft(5, '0');
  final end = slot[5]!.padLeft(5, '0');
  final a = _times.indexWhere((t) => t.$1 == start) + 1;
  final b = _times.indexWhere((t) => t.$2 == end) + 1;
  if (a == first && b == last) return (first, last, null);
  final aligned = a > 0 && b >= a;
  final periods = aligned ? (a, b) : (first, last);
  return (
    periods.$1,
    periods.$2,
    '请核对「$name」：网页标注 $start–$end，按${periodLabel(periods.$1, periods.$2)}导入。',
  );
}

List<int> _weeks(String input) {
  final weeks = <int>{};
  for (final part in input.replaceAll(RegExp(r'\s'), '').split(',')) {
    final range = RegExp(r'^(\d{1,2})(?:[~-](\d{1,2}))?(?:\(([单双])\))?$')
        .firstMatch(part);
    if (range == null) throw const FormatException('无法识别周次');
    final first = int.parse(range[1]!);
    final last = int.parse(range[2] ?? range[1]!);
    if (first < 1 || last > maxScheduleWeeks || first > last) {
      throw const FormatException('请核对周次范围');
    }
    final matches = [
      for (var w = first; w <= last; w++)
        if (range[3] == null || w.isOdd == (range[3] == '单')) w,
    ];
    if (matches.isEmpty) throw const FormatException('请核对单双周');
    weeks.addAll(matches);
  }
  return List.unmodifiable(weeks.toList()..sort());
}

// 上海建桥学院作息时间表（2023–2024 学年第二学期起实施）。
const _times = [
  ('08:20', '09:05'),
  ('09:05', '09:50'),
  ('10:05', '10:50'),
  ('10:50', '11:35'),
  ('12:45', '13:30'),
  ('13:30', '14:15'),
  ('14:30', '15:15'),
  ('15:15', '16:00'),
  ('16:15', '17:00'),
  ('17:00', '17:45'),
  ('18:00', '18:45'),
  ('18:45', '19:30'),
  ('19:45', '20:30'),
  ('20:30', '21:15'),
];
final List<BellPeriod> _bells = List.unmodifiable([
  for (final (index, time) in _times.indexed)
    BellPeriod(
      period: index + 1,
      start: time.$1,
      end: time.$2,
      dayPart: index < 4
          ? '上午'
          : index < 10
          ? '下午'
          : '晚上',
      dayPartCode: index < 4
          ? 'morning'
          : index < 10
          ? 'afternoon'
          : 'evening',
    ),
]);

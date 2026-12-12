import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:superxd/domain/gench_schedule.dart';

const first =
    '示例课程（Java）\n0845\n(3~4,6~18周) (1-2节 8:20-9:50) 临港校区 三教106 李老师\n示例班';
const second =
    '另一门课\n4502\n(3,7~17(单)周) (1-2节 8:20-9:50) 临港校区 四教110 王老师\n甲班;乙班';
const lab =
    '示例实验\n0333\n'
    '(3周) (5-6节 12:45-15:15) 临港校区 实验楼202 张老师\n'
    '(5周) (5-6节 12:45-15:15) 临港校区 实验楼206 张老师';
String splitData(List<String> cells) => jsonEncode({
  'start': '2026-09-07',
  'cells': [
    for (final text in cells) {'day': 2, 'text': text},
  ],
});
String data(String text, {int day = 2, String start = '2026-09-07'}) =>
    jsonEncode({
      'start': start,
      'cells': [
        {'day': day, 'text': text},
      ],
    });

void main() {
  test('时间后另起一行的地点与教师不丢失', () {
    final pack = GenchSchedule.parse(data(lab.replaceAll(' 临港校区', '\n临港校区')));
    final course = pack.courses.single;
    expect(course.teacherName, '张老师');
    expect(course.meetings.map((m) => m.place), ['临港校区 实验楼202', '临港校区 实验楼206']);
  });
  test('同格多行实验按周换教室，另一格补齐末节后不重复也不提示', () {
    final tail = lab.replaceAll('5-6节', '7-7节');
    for (final cells in [
      ['$lab\n示例班\n$second', tail],
      [tail, '$lab\n示例班\n$second'],
    ]) {
      final pack = GenchSchedule.parse(splitData(cells));
      expect(pack.warnings, isEmpty);
      expect(pack.courses.map((course) => course.courseName), ['示例实验', '另一门课']);
      final course = pack.courses.first;
      expect(course.sectionId, '0333');
      expect(course.teacherName, '张老师');
      expect(course.meetings, hasLength(2));
      for (final meeting in course.meetings) {
        expect(meeting.weekday, 2);
        expect((meeting.periodStart, meeting.periodEnd), (5, 7));
      }
      expect(course.meetings.first.weeks, [3]);
      expect(course.meetings.first.place, '临港校区 实验楼202');
      expect(course.meetings.last.weeks, [5]);
      expect(course.meetings.last.place, '临港校区 实验楼206');
    }
  });
  test('只消除完整分段的提示，独立不一致的另一周仍要提示', () {
    final tail = lab.split('\n').take(3).join('\n').replaceFirst('5-6节', '7节');
    final pack = GenchSchedule.parse(splitData([lab, tail]));
    expect(pack.warnings.single, contains('15:15'));
    expect(pack.courses.single.meetings, hasLength(2));
    final different = GenchSchedule.parse(
      splitData([lab, tail.replaceFirst('0333', '0334')]),
    );
    expect(different.courses, hasLength(2));
    expect(different.warnings, isNotEmpty);
  });
  test('拒绝同格伪分段、重复行、范围重叠或缺节及未写完整的下一门课', () {
    final tail = lab.replaceAll('5-6节', '7节');
    for (final cells in [
      [first, first],
      [lab, lab],
      [lab, tail, tail],
      ['$lab\n$tail'],
      [lab, tail.replaceAll('7节', '6-7节')],
      [lab.replaceAll('5-6节', '5节'), tail],
      ['$lab\n下一门缺编号\n(4周) (7节) 示例楼'],
    ]) {
      expect(
        () => GenchSchedule.parse(splitData(cells)),
        throwsFormatException,
      );
    }
  });
  test('实验课表节次较短时采用能精确对齐的上下课时刻，并提示复核', () {
    final pack = GenchSchedule.parse(
      data(first.replaceFirst('1-2节 8:20-9:50', '5-6节 12:45-15:15')),
    );
    expect(pack.courses.single.meetings.single.periodEnd, 7);
    expect(pack.warnings.single, contains('15:15'));
    expect(pack.courses.single.localId!.length, lessThanOrEqualTo(64));
    final odd = GenchSchedule.parse(data(first.replaceFirst('9:50', '9:53')));
    expect(odd.warnings.single, contains('9:53'));
    expect(odd.courses.single.meetings.single.periodEnd, 2);
  });
  test('同一格多课、补课、单双周、班级行和前导零', () {
    final input = jsonEncode({
      'start': '2026-09-07',
      'cells': [
        {'day': 2, 'text': '$first\n$second'},
        {'day': 7, 'text': first.replaceFirst('3~4,6~18', '2')},
        {'day': 5, 'text': second.replaceFirst('3,7~17(单)', '8~18(双)')},
      ],
    });
    final pack = GenchSchedule.parse(input);
    expect(pack.term.key, '2026-0');
    expect(pack.courses, hasLength(2));
    final course = pack.courses.first;
    expect(course.courseName, '示例课程（Java）');
    expect(course.sectionId, '0845');
    expect(course.teacherName, '李老师');
    expect(course.meetings.first.place, '临港校区 三教106');
    expect(course.meetings.first.weeks, [
      3,
      4,
      for (var i = 6; i <= 18; i++) i,
    ]);
    expect(course.meetings.last.weekday, 7);
    expect(course.meetings.last.weeks, [2]);
    expect(pack.courses.last.meetings.first.weeks, [3, 7, 9, 11, 13, 15, 17]);
    expect(pack.courses.last.meetings.last.weeks, [8, 10, 12, 14, 16, 18]);
    expect(pack.bells, hasLength(14));
    expect(pack.bells.first.start, '08:20');
    expect(pack.bells.last.end, '21:15');
  });
  test('春季、全角符号、单节、空白行', () {
    final pack = GenchSchedule.parse(
      data(
        '实验课\r\n\r\n0211\r\n（1～4，6周） （5节 12:45-13:30） 实验楼',
        start: '2027-03-01',
      ),
    );
    expect(pack.term.key, '2026-1');
    final meeting = pack.courses.single.meetings.single;
    expect(meeting.periodStart, 5);
    expect(meeting.periodEnd, 5);
    expect(meeting.weeks, [1, 2, 3, 4, 6]);
    expect(meeting.place, '实验楼');
  });
  test('拒绝无效日期、越界节次、错位、空表和部分识别', () {
    for (final input in [
      '',
      '[]',
      '{}',
      '{"cells":[],"start":"2026-09-07"}',
      data(''),
      data(first, day: 8),
      data(first, start: '2026-02-30'),
      data(first.replaceFirst('1-2节', '5-2节')),
      data(first.replaceFirst('1-2节', '15节')),
      for (final weeks in ['8~2', '0', '54', '2(单)', '3~', '1,,2'])
        data(first.replaceFirst('3~4,6~18', weeks)),
      data('$first\n未知课\n7000\n(不明周) (3-4节 10:05-11:35) 其他'),
      data('$first\n$first'),
      data('x' * 17000),
      'x' * 300000,
    ]) {
      expect(() => GenchSchedule.parse(input), throwsFormatException);
    }
  });
}

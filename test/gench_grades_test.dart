import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:superxd/domain/gench_grades.dart';
import 'package:superxd/domain/grades.dart';

const course = {
  'name': '测试数学',
  'info': '0012 | 基础课 | 学科基础课程 | 必修',
  'credit': '2.0',
  'point': '--',
  'score': '85',
  'details': ['X1:80', 'X2：90', '期末:85'],
};
Map<String, Object> term(String name, [Object row = course]) => {
  'name': name,
  'rows': [row],
};
String sheet(List<Object> terms, {String gpa = '3.20'}) =>
    jsonEncode({'terms': terms, 'gpa': gpa});

void main() {
  test('成绩按真实学期分开，保留精度与分项，累计绩点不作学期汇总', () {
    final data = parseGenchGrades(
      sheet([
        term('2025-2026-1'),
        term('2025-2026-2', {
          ...course,
          'score': '合格',
          'point': '0',
          'details': <String>[],
        }),
      ]),
    );
    expect(data.map((v) => v.term.key), ['2025-0', '2025-1']);
    final view = data.first;
    expect(view.term.label, '2025-2026学年第一学期');
    expect(view.student.loginId, isEmpty);
    expect(view.summaryScope, 'overall');
    expect(view.summary!.gpa, '3.20');
    expect(view.summary!.earnedCredit, isNull);
    final row = view.effective.single;
    expect(row.courseName, '测试数学');
    expect(row.courseCode, '0012');
    expect(row.credit, 2);
    expect(row.gradePoint, isNull);
    expect(row.score, 85);
    expect(row.attributes['课程性质'], '必修');
    expect(row.attributes['X2'], '90');
    expect(row.attributes['期末'], '85');
    expect(row.usualScore, isNull);
    expect(view.original, isEmpty);
    expect(data.last.effective.single.score, '合格');
    expect(data.last.effective.single.gradePoint, 0);
    expect(gradesFromJson(gradesJson(view), view.term).summaryScope, 'overall');
    expect(
      gradeOverviewFromJson(
        gradeOverviewJson(view),
        view.term,
        '',
      ).summaryScope,
      'overall',
    );
  });

  test('未公布、零分、无绩点和重复明细不丢信息', () {
    final data = parseGenchGrades(
      sheet([
        {
          'name': '2025-2026-2',
          'rows': [
            {
              ...course,
              'score': '--',
              'details': ['项目:合格', '项目:良好', '未分项'],
            },
            {...course, 'score': '0'},
          ],
        },
      ], gpa: '--'),
    ).single;
    expect(data.summary, isNull);
    expect(data.effective.first.score, isNull);
    expect(
      data.effective.first.attributes.values,
      containsAll(['合格', '良好', '未分项']),
    );
    expect(data.effective.last.score, 0);
  });

  test('缺课、错学期、异常值和过长数据整份拒绝', () {
    final valid = term('2025-2026-1');
    for (final raw in [
      '{}',
      '{',
      '[]',
      sheet([]),
      sheet([valid, valid]),
      sheet([term('2025-2027-1')]),
      sheet([valid, term('2025-2026-3')]),
      sheet([term('invalid')]),
      sheet([
        {'name': '2025-2026-1', 'rows': <Object>[]},
      ]),
      sheet([valid], gpa: '未知'),
      for (final item in [
        {...course, 'name': ''},
        {...course, 'credit': '-2'},
        {...course, 'point': 'NaN'},
        {...course, 'score': '101'},
        {...course, 'details': List.filled(25, 'a')},
        {...course, 'info': 'bad'},
        {...course, 'name': 'x' * 2300},
        {...course, 'score': false},
      ])
        sheet([valid, term('2025-2026-2', item)]),
      ' ' * 530000,
    ]) {
      expect(() => parseGenchGrades(raw), throwsFormatException);
    }
  });
}

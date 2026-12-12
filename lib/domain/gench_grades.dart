import 'dart:convert';

import 'package:superxd/domain/campus_gateway.dart';
import 'package:superxd/domain/grades.dart';
import 'package:superxd/domain/schedule_store.dart';

const _invalid = FormatException('成绩单格式不完整，请确认已显示全部学期后重试。');

String _text(Object? value, {int limit = 200, bool optional = false}) {
  if (value is! String ||
      value.length > limit ||
      (!optional && value.trim().isEmpty)) {
    throw _invalid;
  }
  return value.trim();
}

bool _missing(String value) =>
    const {'', '--', '—', '-', '未公布'}.contains(value);

num? _number(String value) {
  if (_missing(value)) return null;
  final number = gradeNumber(value);
  if (number == null || !number.isFinite || number < 0 || number > 100) {
    throw _invalid;
  }
  return number;
}

Object? _score(String value) {
  if (_missing(value)) return null;
  if (RegExp(r'^[\u4e00-\u9fffA-Za-z][\u4e00-\u9fffA-Za-z+\-]{0,15}$')
      .hasMatch(value)) {
    return value;
  }
  return _number(value);
}

// 建桥的 X1、X2 等并非固定的平时/期中成绩，按教务的标签与顺序保留。
Map<String, String> _attributes(List<String> info, Object? details) {
  if (details is! List || details.length > 17) throw _invalid;
  final result = <String, String>{
    if (info[1].isNotEmpty) '课程类别': info[1],
    if (info[2].isNotEmpty) '课程模块': info[2],
    if (info[3].isNotEmpty) '课程性质': info[3],
  };
  for (final (index, item) in details.indexed) {
    final text = _text(item);
    final separator = text.indexOf(RegExp('[:：]'));
    final key = separator > 0
        ? text.substring(0, separator).trim()
        : '分项 ${index + 1}';
    final value = separator > 0 ? text.substring(separator + 1).trim() : text;
    if (key.length > 32) throw _invalid;
    var label = key;
    for (var i = 2; result.containsKey(label); i++) {
      label = '$key ($i)';
    }
    result[label] = value.isEmpty ? '未公布' : value;
  }
  return Map.unmodifiable(result);
}

GradeCourse _course(Object? item) {
  if (item is! Map) throw _invalid;
  final info = _text(
    item['info'],
    limit: 600,
  ).split('|').map((v) => v.trim()).toList();
  if (info.length != 4 || info.first.isEmpty || info.first.length > 64) {
    throw _invalid;
  }
  return GradeCourse(
    courseName: _text(item['name']),
    courseCode: info.first,
    credit: _number(_text(item['credit'], limit: 20, optional: true)),
    gradePoint: _number(_text(item['point'], limit: 20, optional: true)),
    score: _score(_text(item['score'], limit: 20, optional: true)),
    attributes: _attributes(info, item['details']),
  );
}

TermRef _term(Object? name) {
  final match = RegExp(r'^(\d{4})-(\d{4})-([12])$').firstMatch(_text(name));
  if (match == null) throw _invalid;
  final year = int.parse(match[1]!);
  if (year < 2000 || year > 2100 || int.parse(match[2]!) != year + 1) {
    throw _invalid;
  }
  final autumn = match[3] == '1';
  return TermRef(
    xn: '$year',
    xq: autumn ? '0' : '1',
    label: '$year-${year + 1}学年第${autumn ? "一" : "二"}学期',
  );
}

List<GradesView> parseGenchGrades(String input) {
  if (input.length > 524288) throw _invalid;
  final Object? data;
  try {
    data = jsonDecode(input);
  } on FormatException {
    throw _invalid;
  }
  if (data is! Map) throw _invalid;
  final terms = data['terms'];
  if (terms is! List || terms.isEmpty || terms.length > 32) throw _invalid;
  final gpa = _text(data['gpa'], limit: 20, optional: true);
  final summary = _number(gpa) == null
      ? null
      : GradeSummary(
          category: '总平均绩点',
          gpa: gpa,
          earnedCredit: null,
          averageScore: null,
          weightedAverage: null,
        );
  final keys = <String>{};
  var count = 0;
  return List.unmodifiable(
    terms.map<GradesView>((group) {
      if (group is! Map) throw _invalid;
      final term = _term(group['name']);
      final rows = group['rows'];
      if (!keys.add(term.key) || rows is! List || rows.isEmpty) throw _invalid;
      count += rows.length;
      if (count > gradeRowsLimit) throw _invalid;
      return GradesView(
        term: term,
        empty: false,
        message: '',
        student: const SessionView(loginId: '', name: '', className: ''),
        summary: summary,
        summaryScope: 'overall',
        effective: List.unmodifiable(rows.map(_course)),
        original: const [],
      );
    }),
  );
}

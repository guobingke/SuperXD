import 'dart:convert';

import 'package:superxd/domain/account.dart';
import 'package:superxd/domain/campus_gateway.dart';
import 'package:superxd/domain/grades.dart';
import 'package:superxd/domain/schedule_store.dart';
import 'package:superxd/local/app_database.dart';

// 确认学号后的个人库持久化整张成绩单，旧版共享库仅保留本次登录的快照。
// 只出现在历史成绩里的学期不混入课表的学期列表。
class GenchGradeSnapshot {
  const GenchGradeSnapshot.empty()
    : terms = const [],
      byTerm = const {},
      byYear = const {},
      count = 0;

  const GenchGradeSnapshot._(this.terms, this.byTerm, this.byYear, this.count);

  final List<TermRef> terms;
  final Map<String, ({GradesView view, String fetchedAt})> byTerm;
  final Map<String, List<GradeTermOverview>> byYear;
  final int count;

  GenchGradeBatch batch(String source, SavedSession? session) {
    final id = session?.loginId;
    if (id == null || !RegExp(r'^[0-9]{6,16}$').hasMatch(id)) {
      throw const GradeDataException('请先确认建桥学号再同步成绩');
    }
    return (
      owner: AccountIdentity(source: source, loginId: id),
      rows: [
        for (final item in byTerm.values)
          (
            term: item.view.term,
            payload: jsonEncode(gradesJson(item.view)),
            summary: jsonEncode(gradeOverviewJson(item.view)),
          ),
      ],
    );
  }

  static Future<GenchGradeSnapshot> restore(
    AppDatabase database,
    String source,
  ) async {
    final session = await database.readSession();
    if (session == null || session.loginId == '建桥本机课表') {
      return const GenchGradeSnapshot.empty();
    }
    final owner = AccountIdentity(source: source, loginId: session.loginId);
    final rows = await database.genchGradeRows(owner);
    if (rows.isEmpty) return const GenchGradeSnapshot.empty();
    final fetchedAt = rows.first.fetchedAt;
    if (rows.length > 32 || rows.any((row) => row.fetchedAt != fetchedAt)) {
      throw const GradeDataException('建桥本机成绩不完整，请重新同步');
    }
    return GenchGradeSnapshot.from([
      for (final row in rows)
        gradesFromJson(decodeGradeJson(row.payload), row.term),
    ], fetchedAt);
  }

  factory GenchGradeSnapshot.from(List<GradesView> views, String fetchedAt) {
    if (views.isEmpty || views.length > 32) {
      throw const GradeDataException('请核对建桥成绩单的学期数量');
    }
    final terms = <TermRef>[];
    final byTerm = <String, ({GradesView view, String fetchedAt})>{};
    final byYear = <String, List<GradeTermOverview>>{};
    var count = 0;
    for (final input in views) {
      final term = input.term;
      if (!RegExp(r'^(20[0-9]{2}|2100)$').hasMatch(term.xn) ||
          (term.xq != '0' && term.xq != '1') ||
          byTerm.containsKey(term.key)) {
        throw const GradeDataException('建桥成绩单的学期无效或重复');
      }
      count += input.effective.length + input.original.length;
      if (input.empty ||
          count > gradeRowsLimit ||
          input.student.loginId.isNotEmpty ||
          input.student.name.isNotEmpty ||
          input.student.className.isNotEmpty) {
        throw const GradeDataException('建桥成绩内容异常，已保留原成绩');
      }
      final view = _validatedCopy(input);
      terms.add(term);
      byTerm[term.key] = (view: view, fetchedAt: fetchedAt);
      byYear
          .putIfAbsent(term.xn, () => [])
          .add(gradeOverviewFromJson(gradeOverviewJson(view), term, fetchedAt));
    }
    terms.sort((a, b) => b.key.compareTo(a.key));
    for (final year in byYear.values) {
      year.sort((a, b) => a.term.xq.compareTo(b.term.xq));
    }
    return GenchGradeSnapshot._(
      List.unmodifiable(terms),
      Map.unmodifiable(byTerm),
      Map.unmodifiable({
        for (final entry in byYear.entries)
          entry.key: List<GradeTermOverview>.unmodifiable(entry.value),
      }),
      count,
    );
  }

  // 复用成绩读取边界校验，避免调用者后续修改传入的列表影响已接收的快照。
  static GradesView _validatedCopy(GradesView input) {
    try {
      final payload = jsonEncode(gradesJson(input));
      final view = gradesFromJson(decodeGradeJson(payload), input.term);
      return GradesView(
        empty: view.empty,
        message: view.message,
        term: view.term,
        student: view.student,
        summary: view.summary,
        summaryScope: view.summaryScope,
        summaries: List.unmodifiable(view.summaries),
        effective: List.unmodifiable(view.effective),
        original: List.unmodifiable(view.original),
      );
    } on JsonUnsupportedObjectError {
      throw const GradeDataException('建桥成绩字段不合法');
    }
  }
}

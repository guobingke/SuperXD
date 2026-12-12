import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:superxd/domain/campus_gateway.dart';
import 'package:superxd/domain/gench_schedule.dart';
import 'package:superxd/domain/gateway_code.dart';
import 'package:superxd/domain/school_profile.dart';
import 'package:superxd/edu/builtin_schools.dart';
import 'package:superxd/page/gench_import_page.dart';
import 'package:superxd/page/gench_webview.dart';
import 'package:superxd/theme/campus_theme.dart';
import 'package:superxd/domain/schedule_store.dart';
import 'package:superxd/page/grades_page.dart';

import 'fixture_campus_gateway.dart';
import 'page_fixture_support.dart';

class _Account extends FixtureAccounts {
  _Account()
    : super(
        FixtureCampusGateway(readText: (name) async => pageFixtures()[name]!),
        signedIn: true,
      );
  String loginId = '1234567';
  String? owner;
  @override
  SessionView get activeSession =>
      SessionView(loginId: loginId, name: '', className: '');
  GenchSchedule? saved;
  List<GradesView> grades = [];
  GatewayResult<T> _ok<T>(T value) => GatewayResult(
    ok: true,
    data: value,
    source: 'memory',
    fetchedAt: '2026-12-12T10:00:00Z',
  );
  @override
  Future<GatewayResult<List<TermRef>>> listGenchGradeTerms() async =>
      _ok(grades.map((v) => v.term).toList());
  @override
  Future<GatewayResult<List<GradeTermOverview>>> readGradeYear(
    String year,
  ) async => _ok([
    for (final v in grades.where((v) => v.term.xn == year))
      GradeTermOverview(
        term: v.term,
        cached: true,
        summaryScope: v.summaryScope,
        summary: v.summary,
        effectiveCount: v.effective.length,
      ),
  ]);
  @override
  Future<GatewayResult<GradesView>> readGrades(TermRef term) async =>
      _ok(grades.firstWhere((v) => v.term.key == term.key));
  @override
  Future<GatewayResult<int>> importGenchGrades(
    List<GradesView> views, {
    required int expectedGeneration,
    String? studentId,
  }) async {
    owner = studentId;
    grades = views;
    return _ok(views.length);
  }

  bool conflicting = false;
  @override
  Future<GatewayResult<LoginView>> openGench({
    GenchSchedule? pack,
    String? expectedRevisionId,
    String? studentId,
    int? expectedGeneration,
    List<GradesView>? gradeViews,
  }) async {
    if (conflicting && expectedRevisionId != 'old') {
      return const GatewayResult(
        ok: false,
        source: 'local',
        fetchedAt: '',
        error: GatewayError(
          code: GatewayCode.revisionConflict,
          message: '不同',
          detail: 'old',
        ),
      );
    }
    owner = studentId;
    if (gradeViews != null) grades = gradeViews;
    saved = pack;
    return const GatewayResult(ok: true, source: 'local', fetchedAt: '');
  }

  @override
  SchoolProfile get activeSchool => builtinGenchSchool;
  @override
  Future<GatewayResult<RevisionView>> importGench(
    GenchSchedule pack, {
    required String? expectedRevisionId,
    List<GradesView>? gradeViews,
    required int expectedGeneration,
    String? studentId,
  }) async {
    owner = studentId;
    if (gradeViews != null) grades = gradeViews;
    saved = pack;
    return const GatewayResult(ok: true, source: 'local', fetchedAt: '');
  }
}

const _grades =
    '{"gpa":"3.40","terms":[{"name":"2025-2026-1","rows":[{"name":"示例","info":"001 | 综合 | 基础 | 必修","credit":"2","point":"3.3","score":"84","details":[]}]}]}';

void main() {
  testWidgets('今天页刷新直接接收课表，取消覆盖不保存，确认后更新', (tester) async {
    final account = _Account();
    await tester.pumpWidget(
      MaterialApp(
        theme: campusTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => syncGench(context, account),
              child: const Text('刷新'),
            ),
          ),
        ),
      ),
    );
    Future<void> receive(String input, {String grades = _grades}) async {
      await tester.tap(find.text('刷新'));
      await tester.pumpAndSettle();
      Navigator.pop(
        tester.element(find.byType(GenchWebView)),
        GenchTransfer(studentId: '1234567', schedule: input, grades: grades),
      );
      await tester.pumpAndSettle();
    }

    await receive('{}');
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(account.saved, isNull);
    final data = jsonEncode({
      'start': '2026-09-07',
      'cells': [
        {'day': 5, 'text': '新课\n0123\n(1~16周) (1-2节 8:20-9:50) 一教101 王老师'},
      ],
    });
    await receive(data);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(account.saved, isNull);
    await receive(data);
    await tester.tap(find.text('替换'));
    await tester.pumpAndSettle();
    expect(account.saved!.courses.single.courseName, '新课');
    expect(account.owner, '1234567');
    expect(account.grades, hasLength(1));
    account.loginId = '建桥本机课表';
    account.saved = null;
    await receive(data);
    expect(account.saved, isNotNull);
    expect(account.owner, '1234567');
    account.saved = null;
    final previous = account.grades;
    await receive(data, grades: '{}');
    await tester.tap(find.text('仅保存课表'));
    await tester.pumpAndSettle();
    expect(account.saved, isNotNull);
    expect(account.grades, same(previous));
  });

  testWidgets('登录页拿到校方课表自动首存；替换先询问，取消不切换', (tester) async {
    final account = _Account();
    final data = jsonEncode({
      'start': '2026-09-07',
      'cells': [
        {'day': 5, 'text': '示例课\n0123\n(1~16周) (1-2节 8:20-9:50) 一教101 王老师'},
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: campusTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => loginGench(context, account),
              child: const Text('校方登录'),
            ),
          ),
        ),
      ),
    );
    Future<void> receive() async {
      await tester.tap(find.text('校方登录'));
      await tester.pumpAndSettle();
      Navigator.pop(
        tester.element(find.byType(GenchWebView)),
        GenchTransfer(studentId: '1234567', schedule: data, grades: _grades),
      );
      await tester.pumpAndSettle();
    }

    await receive();
    expect(account.saved!.courses.single.courseName, '示例课');
    expect(account.owner, '1234567');
    expect(account.grades, hasLength(1));
    expect(find.text('替换'), findsNothing);
    account.saved = null;
    account.conflicting = true;
    await receive();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(account.saved, isNull);
    await receive();
    await tester.tap(find.text('替换'));
    await tester.pumpAndSettle();
    expect(account.saved!.term.key, '2026-0');
  });

  test('工作台与认证页不可读，只在确切的课表页面开始读取', () {
    expect(
      genchCourseTable,
      'https://eams.gench.edu.cn/student/for-std/course-table',
    );
    expect(isGenchTimetable('$genchCourseTable?semester=1'), isTrue);
    for (final url in [
      genchPortal,
      'https://eams.gench.edu.cn/student/login?refer=$genchCourseTable',
      '$genchCourseTable-fake',
      'http://eams.gench.edu.cn/student/for-std/course-table',
    ]) {
      expect(isGenchTimetable(url), isFalse);
    }
  });

  test('等待表格稳定：拒绝短暂的局部数据，换页后不沿用之前的候选', () {
    final reader = GenchTableReader();
    const one = '{"start":"2026-09-07","cells":[]}';
    const two = '{"start":"2027-03-01","cells":[]}';
    expect(reader.accept(''), isNull);
    expect(reader.accept(one), isNull);
    expect(reader.accept(two), isNull);
    expect(reader.accept(''), isNull);
    expect(reader.accept(two), isNull);
    expect(reader.accept(jsonEncode(two)), two);
  });

  test('只允许学校 HTTPS 网页；兼容两种平台的 WebView 字符串格式', () {
    expect(isGenchPage('https://my.gench.edu.cn/'), isTrue);
    for (final url in [
      'http://my.gench.edu.cn',
      'https://gench.edu.cn.example.org/',
      'https://wronggench.edu.cn',
      'file:///home',
    ]) {
      expect(isGenchPage(url), isFalse);
    }
    const input = '{"start":"2026-09-07","cells":[]}';
    expect(decodeGenchResult(jsonEncode(input)), input);
    expect(decodeGenchResult(input), input);
    expect(() => decodeGenchResult(''), throwsFormatException);
  });

  testWidgets('工作台不可用时原路返回，仍可使用电脑导入', (tester) async {
    final account = _Account()..loginId = '建桥本机课表';
    await tester.pumpWidget(
      MaterialApp(
        theme: campusTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => showGenchImport(context, genchAccount(account)!),
              child: const Text('打开导入'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开导入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录建桥工作台并同步'));
    await tester.pumpAndSettle();
    expect(find.textContaining('工作台打开失败'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('从电脑导入'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(account.saved, isNull);
  });

  testWidgets('建桥成绩：应用内同步、学期切换、明细，取消不影响已读成绩', (tester) async {
    final account = _Account();
    await tester.pumpWidget(
      MaterialApp(
        theme: campusTheme(),
        home: GradesPage(gateway: account),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> receive(String? response) async {
      await tester.tap(find.text('同步'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<GenchWebView>(find.byType(GenchWebView)).grades,
        isTrue,
      );
      Navigator.pop(
        tester.element(find.byType(GenchWebView)),
        response == null
            ? null
            : GenchTransfer(studentId: '1234567', grades: response),
      );
      await tester.pumpAndSettle();
    }

    expect(find.textContaining('按学号'), findsOneWidget);
    await receive(
      jsonEncode({
        'gpa': '3.40',
        'terms': [
          for (final i in [2, 1])
            {
              'name': '2025-2026-$i',
              'rows': [
                {
                  'name': '教学示例$i',
                  'info': '001 | 综合 | 基础 | 必修',
                  'credit': '2',
                  'point': '3.3',
                  'score': '84',
                  'details': ['X1:85', '期末:83'],
                },
              ],
            },
        ],
      }),
    );
    expect(find.text('总平均绩点'), findsOneWidget);
    expect(find.text('3.40'), findsOneWidget);
    expect(find.text('教学示例2'), findsOneWidget);
    await tester.tap(find.text('学年概览'));
    await tester.pumpAndSettle();
    expect(find.text('总平均绩点'), findsOneWidget);
    expect(find.textContaining('汇总范围未核实'), findsNothing);
    await tester.tap(find.text('学期详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第一学期'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('教学示例1'));
    await tester.pumpAndSettle();
    expect(find.text('X1'), findsOneWidget);
    expect(find.text('期末'), findsOneWidget);
    expect(find.text('原始成绩'), findsNothing);
    await tester.tap(find.byTooltip('关闭详情'));
    await tester.pumpAndSettle();
    await receive(null);
    expect(account.grades, hasLength(2));
    expect(account.saved, isNull);
    await receive(
      jsonEncode({
        'gpa': '3.50',
        'terms': [
          {
            'name': '2025-2026-1',
            'rows': [
              {
                'name': '残缺示例',
                'info': '001 | 综合 | 基础 | 必修',
                'credit': '2',
                'point': '3.3',
                'score': '84',
                'details': <String>[],
              },
            ],
          },
        ],
      }),
    );
    expect(find.textContaining('学期减少'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(account.grades, hasLength(2));
    await receive('{}');
    expect(find.textContaining('成绩单格式'), findsOneWidget);
    expect(account.grades, hasLength(2));
  });

  testWidgets('个人账号不接收无归属的离线课表', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: campusTheme(),
        home: GenchImportPage(gateway: _Account()),
      ),
    );
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('进入本机课表'), findsOneWidget);
  });

  testWidgets('粘贴导入须先预览，错误输入和取消不保存', (tester) async {
    final account = _Account()..loginId = '建桥本机课表';
    await tester.pumpWidget(
      MaterialApp(
        theme: campusTheme(),
        home: GenchImportPage(gateway: account),
      ),
    );
    Future<void> tap(String text) async {
      final button = find.text(text).last;
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), 'bad');
    await tap('预览课表');
    expect(find.textContaining('完整内容'), findsOneWidget);
    expect(account.saved, isNull);
    final data = jsonEncode({
      'start': '2026-09-07',
      'cells': [
        {'day': 1, 'text': '课堂示例\n0123\n(1~16周) (1-2节 8:20-9:50) 一教101 王老师'},
      ],
    });
    await tester.enterText(find.byType(TextField), data);
    await tap('预览课表');
    expect(find.textContaining('课堂示例'), findsOneWidget);
    await tap('返回修改');
    expect(account.saved, isNull);
    await tap('预览课表');
    await tap('确认替换');
    expect(account.saved!.term.key, '2026-0');
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/page/gench_notices.dart';
import 'package:superxd/page/gench_webview.dart';
import 'package:superxd/page/gench_notice_web.dart';
import 'package:superxd/theme/campus_theme.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'fixture_campus_gateway.dart';
import 'page_fixture_support.dart';

class _Notices extends FixtureAccounts {
  _Notices()
    : super(
        FixtureCampusGateway(readText: (name) async => pageFixtures()[name]!),
        signedIn: true,
      );
  GenchInbox inbox = const GenchInbox();
  int reads = 0;
  @override
  Future<GenchInbox> readGenchNotices() async {
    reads++;
    return inbox;
  }

  @override
  Future<GenchInbox> saveGenchNotices(
    List<GenchNotice> items, {
    required int expectedGeneration,
    required bool sync,
  }) async {
    expect(expectedGeneration, generation);
    return inbox = inbox.merge(items, syncedAt: sync ? DateTime.now() : null);
  }
}

class _Platform extends WebViewPlatform {
  int webCount = 0;
  late _Delegate navigation;
  late _Controller web;
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    webCount++;
    return web = _Controller(params);
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => navigation = _Delegate(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _View(params);

  void finish(String url) {
    navigation.start(url);
    navigation.end(url);
  }
}

class _View extends PlatformWebViewWidget {
  _View(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _Delegate extends PlatformNavigationDelegate {
  _Delegate(super.params) : super.implementation();
  late NavigationRequestCallback navigate;
  late PageEventCallback start;
  late PageEventCallback end;
  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async => navigate = callback;
  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async =>
      start = callback;
  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async =>
      end = callback;
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {}
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params) : super.implementation();
  final requests = <String>[];
  final scripts = <String>[];
  final replies = <Object>[];
  Object reply = 0;
  int backs = 0;
  @override
  Future<bool> canGoBack() async => true;
  @override
  Future<void> goBack() async => backs++;
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate delegate,
  ) async {}
  @override
  Future<void> loadRequest(LoadRequestParams params) async =>
      requests.add(params.uri.toString());
  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    scripts.add(javaScript);
    return replies.isEmpty ? reply : replies.removeAt(0);
  }
}

void main() {
  const dashboard = 'https://my.gench.edu.cn/FAP5.Portal/pc2.html?rnd=123';
  const identity = 'https://my.gench.edu.cn/FAP5.IdentityServer/SignIn2.html';
  const mobile = 'https://my.gench.edu.cn/FAP5.Portal/mobile.html?rnd=123';
  Future<_Platform> open(
    WidgetTester tester, {
    _Notices? account,
    bool notices = false,
    bool grades = false,
    ValueChanged<GenchTransfer?>? onDone,
  }) async {
    // 避免磁盘读取和上一条测试缓存的 Future 与虚拟时钟竞争。
    const assets = [
      'tool/gench_portal.js',
      'tool/gench_notices.js',
      'tool/gench_import.html',
      'tool/gench_grades.js',
    ];
    for (final path in assets) {
      rootBundle.evict(path);
    }
    tester.binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/assets',
      (data) async {
        final path = utf8.decode(
          data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        return assets.contains(path)
            ? File(path).readAsBytesSync().buffer.asByteData()
            : null;
      },
    );
    final platform = _Platform();
    WebViewPlatform.instance = platform;
    await tester.pumpWidget(
      MaterialApp(
        theme: campusTheme(),
        home: account != null
            ? Scaffold(body: GenchNotices(account: account))
            : notices
            ? const Scaffold(body: NoticeLogin())
            : onDone == null
            ? GenchWebView(grades: grades)
            : Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    onDone(
                      await Navigator.push<GenchTransfer>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => GenchWebView(grades: grades),
                        ),
                      ),
                    );
                  },
                  child: const Text('开始'),
                ),
              ),
      ),
    );
    await tester.pumpAndSettle();
    if (onDone != null) {
      await tester.tap(find.text('开始'));
      await tester.pumpAndSettle();
    }
    if (account == null) {
      expect(platform.web.requests, ['https://my.gench.edu.cn/']);
    }
    return platform;
  }

  testWidgets('首次同步只存列表，点开才确认已读，返回后从缓存阅读', (tester) async {
    final account = _Notices();
    final p = await open(tester, account: account);
    expect(p.webCount, 0);
    const home = '{"state":"opened","count":1}';
    const unread =
        '{"state":"list","read":false,"end":true,"items":[{"date":"","source":"教务处","title":"合成公告"}]}';
    Future<void> run(List<String> states) async {
      await tester.pumpAndSettle();
      p.web.replies.addAll(states);
      p.finish(mobile);
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      await tester.pumpAndSettle();
      expect(p.web.replies, isEmpty);
    }

    await tester.tap(find.text('同步公告'));
    await run([
      home,
      unread,
      '{"state":"tab"}',
      '{"state":"list","read":true,"end":true,"items":[]}',
    ]);
    expect(account.inbox.items.single.read, isFalse);
    expect(find.text('未读 1'), findsOneWidget);
    await tester.tap(find.text('合成公告'));
    await run([
      home,
      unread,
      '{"state":"selected"}',
      '{"state":"detail","read":false,"body":"正文内容"}',
      '{"state":"marked"}',
      '{"state":"detail","read":true,"body":"正文内容"}',
    ]);
    expect(find.text('正文内容'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('已读 1'), findsOneWidget);
    await tester.tap(find.text('合成公告'));
    await tester.pumpAndSettle();
    expect(find.text('正文内容'), findsOneWidget);
    expect(p.webCount, 2);
  });

  testWidgets('只在返回已同步的过期列表时自动更新，断网可读已缓存正文', (tester) async {
    final account = _Notices()
      ..inbox = GenchInbox(
        items: const [
          GenchNotice(title: '已保存', date: '', read: true, body: '离线正文'),
        ],
        syncedAt: DateTime.now(),
      );
    final p = await open(tester, account: account);
    expect(p.webCount, 0);
    await tester.tap(find.text('已保存'));
    await tester.pumpAndSettle();
    expect(find.text('离线正文'), findsOneWidget);
    account.inbox = GenchInbox(
      items: account.inbox.items,
      syncedAt: DateTime(2020),
    );
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(p.webCount, 1);
    await tester.tap(find.text('已保存'));
    await tester.pumpAndSettle();
    expect(find.text('离线正文'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(p.webCount, 1);
  });

  testWidgets('公告再认证页面只允许校方导航，认证页不运行脚本', (tester) async {
    final platform = await open(tester, notices: true);
    platform.navigation.end(identity);
    await tester.pump();
    expect(platform.web.scripts, isEmpty);
    expect(
      await platform.navigation.navigate(
        NavigationRequest(url: 'https://example.org/', isMainFrame: true),
      ),
      NavigationDecision.prevent,
    );
    expect(
      await platform.navigation.navigate(
        NavigationRequest(url: mobile, isMainFrame: true),
      ),
      NavigationDecision.navigate,
    );
  });

  for (final skip in [false, true]) {
    testWidgets(skip ? '成绩未公布时用户可主动只存课表' : '联合读取成功只返回一份已核对的数据', (tester) async {
      final results = <GenchTransfer?>[];
      final p = await open(tester, onDone: results.add);
      Future<void> read(String url, String reply) async {
        p.web.reply = reply;
        p.finish(url);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      await read(genchCourseTable, '{"studentId":"1234567","table":"{}"}');
      expect(results, isEmpty);
      await read(
        '$genchGradeSheet/semester-index/12',
        skip ? '' : '{"gpa":"3.2"}',
      );
      expect(results, isEmpty);
      if (skip) {
        await tester.pump(const Duration(seconds: 20));
        await tester.tap(find.text('仅保存课表'));
      } else {
        await read(genchCourseTable, '{"studentId":"1234567"}');
      }
      await tester.pumpAndSettle();
      expect(results.single!.studentId, '1234567');
      expect(results.single!.schedule, '{}');
      expect(results.single!.grades, skip ? null : '{"gpa":"3.2"}');
    });
  }

  testWidgets('成绩从校方入口跳转，只核对课表抬头，不读取登录或相似地址，不拼接学生标识', (tester) async {
    const sheet = 'https://eams.gench.edu.cn/student/for-std/grade/sheet';
    final p = await open(tester, grades: true);
    p.finish(identity);
    await tester.pumpAndSettle();
    expect(p.web.scripts, isEmpty);
    p.finish('https://eams.gench.edu.cn/student/home');
    await tester.pumpAndSettle();
    expect(p.web.requests, [genchPortal, genchCourseTable]);
    p.web.reply = '{"studentId":"1234567"}';
    p.finish(genchCourseTable);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(p.web.requests.last, sheet);
    p.web.reply = '';
    p.finish(sheet);
    await tester.pump(const Duration(seconds: 1));
    expect(p.web.requests, [genchPortal, genchCourseTable, sheet]);
    expect(p.web.scripts.last, contains('readGenchStudentId'));
    expect(isGenchGradeSheet(genchCourseTable), isFalse);
    expect(isGenchGradeSheet('$sheet/semester-index/12/more'), isFalse);
    expect(isGenchGradeSheet('$sheet/semester-index/12?example=1'), isTrue);
    expect(
      isGenchGradeSheet(
        '${genchPortal}student/for-std/grade/sheet/semester-index/12',
      ),
      isFalse,
    );
    p.finish('$sheet/semester-index/12');
    await tester.pumpAndSettle();
    expect(p.web.scripts.last, contains('readGenchGrades'));
    expect(p.web.scripts.last, isNot(contains('readGenchTimetable')));
    await tester.pump(const Duration(seconds: 25));
    expect(find.textContaining('未读到完整成绩单'), findsOneWidget);
    await tester.tap(find.text('重新读取'));
    await tester.pump();
    expect(p.web.requests, hasLength(3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('联合读取须二次核对学号，换号时不返回数据', (tester) async {
    final p = await open(tester);
    expect(find.text('取消同步'), findsOneWidget);
    Future<void> stable(String url, String result) async {
      p.web.reply = result;
      p.finish(url);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    await stable(genchCourseTable, '{"studentId":"1234567","table":"{}"}');
    expect(p.web.requests.last, genchGradeSheet);
    await stable('$genchGradeSheet/semester-index/12', '{"terms":[]}');
    expect(p.web.requests.last, genchCourseTable);
    await stable(genchCourseTable, '{"studentId":"7654321"}');
    expect(find.textContaining('账号不一致'), findsOneWidget);
    expect(find.text('仅保存课表'), findsNothing);
  });

  testWidgets('统一认证页面不执行脚本，等待内嵌教务加载后才读取课表', (tester) async {
    final p = await open(tester);
    p.finish(identity);
    await tester.pump(const Duration(seconds: 2));
    expect(p.web.scripts, isEmpty);
    expect(find.text('已进入教务，读取课表'), findsNothing);
    p.web.reply = 2;
    p.finish(dashboard);
    await tester.pumpAndSettle();
    expect(p.web.scripts.first, contains('advanceGenchPortal'));
    expect(p.web.requests, [genchPortal]);
    p.web.reply = 3;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(p.web.requests, [genchPortal, genchCourseTable]);
    p.web.reply = '';
    p.finish(genchCourseTable);
    await tester.pumpAndSettle();
    expect(p.web.scripts.last, contains('readGenchTimetable'));
    await tester.tap(find.text('查看校方网页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新读取'));
    await tester.pump();
    expect(p.web.requests, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('教务未就绪时保留电脑版工作台，不退回手机版；可手动继续', (tester) async {
    final p = await open(tester);
    p.finish('https://eams.gench.edu.cn/student/home');
    await tester.pump();
    expect(p.web.requests.last, genchCourseTable);
    p.finish('https://eams.gench.edu.cn/student/login');
    await tester.pump();
    expect(p.web.requests, [
      genchPortal,
      genchCourseTable,
      dashboard.split('?').first,
    ]);
    p.finish(dashboard);
    await tester.pumpAndSettle();
    expect(p.web.scripts, isEmpty);
    await tester.tap(find.text('已进入教务，读取课表'));
    await tester.pump();
    expect(p.web.requests.last, genchCourseTable);
    await tester.tap(find.text('查看校方网页'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('返回工作台'));
    await tester.pump();
    expect(p.web.requests.last, genchPortal);
  });

  testWidgets('其他工作台页面不自动点菜单，离开工作台取消等待', (tester) async {
    final p = await open(tester);
    p.finish('${dashboard.split('?').first}.other');
    await tester.pump();
    expect(p.web.scripts, isEmpty);
    p.finish(dashboard);
    await tester.pumpAndSettle();
    final calls = p.web.scripts.length;
    expect(calls, greaterThan(0));
    p.finish(identity);
    p.web.reply = 3;
    await tester.pump(const Duration(seconds: 30));
    expect(p.web.scripts, hasLength(calls));
    expect(p.web.requests, [genchPortal]);
  });

  testWidgets('中途认证后恢复一次，再次失效则手动继续，不在登录页运行脚本', (tester) async {
    final p = await open(tester);
    Future<void> throughPortal() async {
      p.web.reply = 2;
      p.finish(dashboard);
      await tester.pumpAndSettle();
      p.web.reply = 3;
      await tester.pump(const Duration(seconds: 1));
      expect(p.web.requests.last, genchCourseTable);
    }

    await throughPortal();
    final before = p.web.scripts.length;
    p.finish('$identity?example=1');
    await tester.pumpAndSettle();
    expect(find.textContaining('登录后将自动继续'), findsOneWidget);
    expect(p.web.scripts, hasLength(before));
    await throughPortal();
    expect(p.web.requests, [genchPortal, genchCourseTable, genchCourseTable]);
    final calls = p.web.scripts.length;
    p.finish(identity);
    p.finish(dashboard);
    await tester.pumpAndSettle();
    expect(p.web.scripts, hasLength(calls));
    expect(find.text('已进入教务，读取课表'), findsOneWidget);
  });

  testWidgets('登录后直返成绩页先重新核对，二次失效后直返课表不自动读', (tester) async {
    final p = await open(tester);
    p.finish('https://eams.gench.edu.cn/student/home');
    await tester.pumpAndSettle();
    p.finish(identity);
    p.finish(identity);
    p.finish('$genchGradeSheet/semester-index/12');
    await tester.pumpAndSettle();
    expect(p.web.requests, [genchPortal, genchCourseTable, genchCourseTable]);
    expect(p.web.scripts, isEmpty);
    p.finish(identity);
    p.finish(genchCourseTable);
    await tester.pumpAndSettle();
    expect(p.web.scripts, isEmpty);
    expect(find.text('重新读取'), findsOneWidget);
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    expect(p.web.scripts, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('没有经过认证直接退回工作台时不循环', (tester) async {
    final p = await open(tester);
    p.finish('https://eams.gench.edu.cn/student/home');
    await tester.pumpAndSettle();
    p.finish(dashboard);
    await tester.pumpAndSettle();
    expect(p.web.scripts, isEmpty);
    expect(find.text('已进入教务，读取课表'), findsOneWidget);
  });

  for (final gradesOnly in [false, true]) {
    testWidgets('认证中断后重新核对并丢弃旧数据，保留同步模式 gradesOnly=$gradesOnly', (
      tester,
    ) async {
      final results = <GenchTransfer?>[];
      final p = await open(tester, grades: gradesOnly, onDone: results.add);
      Future<void> read(String url, String value) async {
        p.web.reply = value;
        p.finish(url);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      await read(genchCourseTable, '{"studentId":"1234567","table":"old"}');
      await read('$genchGradeSheet/semester-index/12', '{"old":true}');
      expect(p.web.requests.last, genchCourseTable);
      p.finish(identity);
      await tester.pumpAndSettle();
      expect(find.text('仅保存课表'), findsNothing);
      p.web.reply = true;
      p.finish(mobile);
      await tester.pumpAndSettle();
      expect(p.web.requests.last, dashboard.split('?').first);
      p.web.reply = 2;
      p.finish(dashboard);
      await tester.pumpAndSettle();
      p.web.reply = 3;
      await tester.pump(const Duration(seconds: 1));
      expect(p.web.requests.last, genchCourseTable);
      await read(genchCourseTable, '{"studentId":"1234567","table":"new"}');
      expect(results, isEmpty);
      expect(p.web.requests.last, genchGradeSheet);
      await read('$genchGradeSheet/semester-index/12', '{"new":true}');
      await read(genchCourseTable, '{"studentId":"1234567"}');
      expect(results.single!.schedule, gradesOnly ? null : 'new');
      expect(results.single!.grades, '{"new":true}');
    });
  }

  testWidgets('首次绑定中途重登换号，拒绝保存，返回后不再继续', (tester) async {
    final results = <GenchTransfer?>[];
    final p = await open(tester, onDone: results.add);
    p.web.reply = '{"studentId":"1234567","table":"old"}';
    p.finish(genchCourseTable);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    p.finish(identity);
    await tester.pumpAndSettle();
    p.web.reply = '{"studentId":"7654321","table":"new"}';
    p.finish(genchCourseTable);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('账号不一致'), findsOneWidget);
    expect(find.text('仅保存课表'), findsNothing);
    expect(results, isEmpty);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    p.finish(dashboard);
    await tester.pump(const Duration(seconds: 30));
    expect(results, [null]);
    expect(p.web.requests, [genchPortal, genchGradeSheet]);
  });

  testWidgets('菜单超时不直达教务，提示通过工作台手动进入', (tester) async {
    final p = await open(tester);
    p.finish(dashboard);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    expect(p.web.requests, [genchPortal]);
    expect(find.textContaining('看到教务首页后'), findsOneWidget);
    expect(find.text('已进入教务，读取课表'), findsOneWidget);
  });

  testWidgets('手机工作台转电脑版一次，窄屏展开后等待嵌入教务，才能访问课表', (tester) async {
    final p = await open(tester);
    p.web.reply = true;
    p.finish(mobile);
    await tester.pumpAndSettle();
    expect(p.web.requests, [genchPortal, dashboard.split('?').first]);
    expect(find.text('已进入教务，读取课表'), findsNothing);
    p.web.reply = 4;
    p.finish(dashboard);
    await tester.pumpAndSettle();
    for (final step in [1, 2, 3]) {
      expect(p.web.requests, hasLength(2));
      expect(find.text('已进入教务，读取课表'), findsNothing);
      p.web.reply = step;
      await tester.pump(const Duration(milliseconds: 700));
    }
    expect(p.web.requests.last, genchCourseTable);
  });

  testWidgets('电脑版被重定向回手机版，不重复切换、不提供错误的直读按钮', (tester) async {
    final p = await open(tester);
    p.web.reply = true;
    p.finish(mobile);
    await tester.pumpAndSettle();
    p.finish(mobile);
    await tester.pump(const Duration(seconds: 30));
    expect(p.web.requests, [genchPortal, dashboard.split('?').first]);
    expect(find.text('已进入教务，读取课表'), findsNothing);
    expect(find.text('电脑版工作台'), findsOneWidget);
    expect(find.textContaining('电脑导入'), findsOneWidget);
  });

  testWidgets('其他门户 HTML 页面没有工作台菜单时不切换', (tester) async {
    final p = await open(tester);
    p.web.reply = false;
    p.finish('https://my.gench.edu.cn/FAP5.Portal/other.html');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    expect(p.web.requests, [genchPortal]);
    expect(find.text('已进入教务，读取课表'), findsNothing);
  });
}

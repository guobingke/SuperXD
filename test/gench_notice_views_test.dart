import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/page/gench_notice_views.dart';
import 'package:superxd/theme/campus_theme.dart';

const _unread = GenchNotice(title: '校历调整通知', date: '2026-09-02', read: false);
const _read = GenchNotice(title: '图书馆开放时间', date: '2026-09-01', read: true);
const _inbox = GenchInbox(items: [_unread, _read]);

Widget _list({
  GenchInbox inbox = _inbox,
  bool busy = false,
  String? hint,
  VoidCallback? login,
  ValueChanged<GenchNotice>? open,
  Future<void> Function()? refresh,
}) => MaterialApp(
  theme: campusTheme(),
  home: Scaffold(
    body: Column(
      children: [
        Expanded(
          child: GenchNoticeList(
            inbox: inbox,
            busy: busy,
            hint: hint,
            onLogin: login,
            onOpen: open ?? (_) {},
            onRefresh: refresh ?? () async {},
          ),
        ),
      ],
    ),
  ),
);

Widget _article(
  GenchNotice notice, {
  String? hint,
  bool busy = false,
  VoidCallback? login,
  VoidCallback? retry,
}) => MaterialApp(
  theme: campusTheme(),
  home: GenchNoticeArticle(notice: notice, busy: busy, hint: hint, onLogin: login, onRetry: retry ?? () {}),
);

void main() {
  testWidgets('筛选和刷新不打开公告，点标题才打开对应一条，保留校方已读状态', (tester) async {
    final opened = <GenchNotice>[];
    var refreshed = 0;
    await tester.pumpWidget(
      _list(
        inbox: GenchInbox(items: _inbox.items, syncedAt: DateTime.utc(2025, 1, 1, 1, 2)),
        open: opened.add,
        refresh: () async {
          refreshed++;
        },
      ),
    );
    expect(find.text('通知公告'), findsOneWidget);
    expect(find.textContaining('最近同步'), findsOneWidget);
    expect(find.textContaining('09:02'), findsOneWidget);
    expect(find.text('全部 2'), findsOneWidget);
    expect(find.text(_unread.date), findsOneWidget);
    await tester.tap(find.text('未读 1'));
    await tester.pumpAndSettle();
    expect(find.text(_read.title), findsNothing);
    await tester.tap(find.text('已读 1'));
    await tester.pumpAndSettle();
    expect(find.text(_unread.title), findsNothing);
    await tester.tap(find.byTooltip('刷新公告'));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    expect(opened, isEmpty);
    await tester.tap(find.text(_read.title));
    await tester.pump();
    expect(opened, [_read]);
    expect(_unread.read, isFalse);
  });

  testWidgets('后台同步和手动刷新期间只能打开已读且有正文的缓存公告', (tester) async {
    final cached = _read.copyWith(body: '可离线阅读的正文');
    final inbox = GenchInbox(items: [
      cached,
      _unread.copyWith(body: '未读公告的缓存正文'),
      const GenchNotice(title: '缺少正文', date: '', read: true),
      const GenchNotice(title: '空白正文', date: '', read: true, body: '  \n '),
    ]);
    for (final busy in [true, false]) {
      final gate = Completer<void>();
      final opened = <GenchNotice>[];
      await tester.pumpWidget(_list(inbox: inbox, busy: busy, open: opened.add, refresh: () => gate.future));
      if (!busy) {
        await tester.tap(find.byTooltip('刷新公告'));
        await tester.pump();
      }
      for (final item in inbox.items) {
        await tester.tap(find.text(item.title));
      }
      expect(opened, [cached]);
      gate.complete();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('同步未完成时按钮、下拉和未读公告点击均不能重复触发', (tester) async {
    final gate = Completer<void>();
    var refreshed = 0, opened = 0;
    await tester.pumpWidget(
      _list(
        refresh: () {
          refreshed++;
          return gate.future;
        },
        open: (_) => opened++,
      ),
    );
    await tester.tap(find.byTooltip('刷新公告'));
    await tester.pump();
    await tester.tap(find.byTooltip('刷新公告'));
    await tester.tap(find.text(_unread.title));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 380));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    expect(opened, 0);
    gate.complete();
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _list(
        busy: true,
        open: (_) => opened++,
        refresh: () async {
          refreshed++;
        },
      ),
    );
    await tester.tap(find.text(_unread.title));
    await tester.tap(find.byTooltip('刷新公告'));
    expect(refreshed, 1);
    expect(opened, 0);
  });

  testWidgets('空列表也可以下拉，失败可重试或登录，错误不盖住缓存', (tester) async {
    var refreshed = 0, logins = 0;
    Future<void> refresh() async {
      refreshed++;
    }

    await tester.pumpWidget(_list(inbox: const GenchInbox(), refresh: refresh));
    expect(find.text('同步公告'), findsOneWidget);
    expect(find.text('按账号将公告存到本机。点开未读公告时，校方也会记为已读。'), findsOneWidget);
    expect(refreshed, 0);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 380));
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    await tester.pumpWidget(_list(hint: '连接超时', refresh: refresh));
    expect(find.text('连接超时'), findsOneWidget);
    expect(find.text(_unread.title), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(refreshed, 2);
    await tester.pumpWidget(_list(hint: '请重新登录', login: () => logins++));
    await tester.tap(find.text('登录工作台'));
    expect(logins, 1);
  });

  testWidgets('首次同步只在点按钮时触发，异常可重试，已同步的空列表不再展示首次提示', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      _list(
        inbox: const GenchInbox(),
        refresh: () async {
          if (++calls == 1) throw StateError('test');
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.tap(find.text('同步公告'));
    await tester.pumpAndSettle();
    expect(find.text('公告同步失败，请稍后重试。'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    await tester.pumpWidget(_list(inbox: GenchInbox(syncedAt: DateTime.utc(2026))));
    expect(find.text('暂无公告'), findsOneWidget);
    expect(find.text('同步公告'), findsNothing);
    expect(find.byTooltip('刷新公告'), findsOneWidget);
  });

  testWidgets('无日期时显示校方来源，正文也不补造日期', (tester) async {
    const notice = GenchNotice(title: '校园活动', source: '教务处', date: '', read: true, body: '正文');
    await tester.pumpWidget(_list(inbox: const GenchInbox(items: [notice])));
    expect(find.text('教务处'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    await tester.pumpWidget(_article(notice));
    expect(find.text('教务处'), findsOneWidget);
    expect(find.text('正文'), findsOneWidget);
  });

  testWidgets('窄屏大字标题允许多行，筛选结果为空时保留切换入口', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final notice = GenchNotice(title: '秋季学期迎新活动安排及报到地点说明' * 5, date: _unread.date, read: false);
    await tester.pumpWidget(_list(inbox: GenchInbox(items: [notice])));
    expect(tester.getSize(find.text(notice.title)).height, greaterThan(38));
    await tester.tap(find.text('已读 0'));
    await tester.pumpAndSettle();
    expect(find.text('暂无已读公告'), findsOneWidget);
    expect(find.text('全部 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('离线正文按纯文本显示，可选中、可滚动，提示不遮住内容', (tester) async {
    final body = '<b>不是网页</b>\n${'报到安排详见附件。\n' * 80}';
    await tester.pumpWidget(_article(_read.copyWith(body: body), hint: '同步失败'));
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.text(_read.title), findsOneWidget);
    expect(find.text(_read.date), findsOneWidget);
    expect(find.text('同步失败'), findsOneWidget);
    expect(find.textContaining('离线'), findsOneWidget);
    expect(find.descendant(of: find.byType(SelectionArea), matching: find.text(body)), findsOneWidget);
    final before = tester.getTopLeft(find.text(body)).dy;
    await tester.drag(find.byType(ListView), const Offset(0, -340));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text(body)).dy, lessThan(before));
  });

  testWidgets('详情页正文缺失时有加载、失败重试和校方登录入口', (tester) async {
    var retries = 0, logins = 0;
    await tester.pumpWidget(_article(_unread, busy: true));
    expect(find.textContaining('正在加载'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    await tester.pumpWidget(_article(_unread, hint: '读取失败', retry: () => retries++));
    await tester.tap(find.text('重试'));
    expect(retries, 1);
    await tester.pumpWidget(_article(_unread, hint: '登录已过期', login: () => logins++));
    await tester.tap(find.text('登录工作台'));
    expect(logins, 1);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/domain/gench_schedule.dart';
import 'package:superxd/gateway/account_access.dart';
import 'package:superxd/gateway/account_gateway.dart';
import 'package:superxd/local/account_store.dart';

const _a = GenchNotice(title: '示例讲座', date: '2026-10-01', read: false);
const _b = GenchNotice(title: '示例讲座', date: '2026-10-02', read: false);
const _c = GenchNotice(title: '示例展览', date: '2026-10-02', read: true);

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('列表截断，未读新公告与范围外的已读公告同名时不套用旧正文', () {
    const target = GenchNotice(
      title: '活动公告',
      source: '教务处',
      date: '',
      read: false,
    );
    final old = GenchInbox(items: [target.copyWith(read: true, body: '旧正文')]);
    final merged = old.merge([
      target,
      for (var i = 1; i < GenchInbox.limit; i++)
        GenchNotice(title: '其它$i', date: '', read: true),
    ], syncedAt: DateTime.now());
    expect(merged.items.first.read, isFalse);
    expect(merged.items.first.body, isEmpty);
  });

  test('公告以日期、标题、来源识别，已读、正文不参与标识', () {
    final detail = _a.copyWith(read: true, body: '正文');
    expect(detail.id, _a.id);
    expect(detail.id, isNot(_b.id));
    expect(_b.id, isNot(_c.id));
    expect(detail.copyWith(read: false).body, '正文');
    expect(detail.copyWith(body: '').read, isTrue);
    expect((_a.read, _a.body), (false, ''));
    const source = GenchNotice(
      title: '示例讲座',
      date: '2026-10-01',
      source: '示例学院',
      read: false,
    );
    expect(source.id, isNot(_a.id));
    expect(source.copyWith(read: true, body: '正文').source, '示例学院');
    const left = GenchNotice(title: '甲:乙', date: '', source: '丙', read: false);
    const right = GenchNotice(title: '甲', date: '', source: '乙:丙', read: false);
    expect(left.id, isNot(right.id));
    expect(const GenchInbox().items, isEmpty);
    expect(const GenchInbox().syncedAt, isNull);
  });

  group('建桥公告个人库', () {
    late Directory dir;
    late AccountGateway gateway;
    late DateTime now;
    const first = '90000001';
    const second = '90000002';

    Future<AccountGateway> open() async => AccountGateway(
      store: await AccountStore.open(directory: dir.path),
      now: () => now,
    );

    Future<void> login([String id = first]) async {
      final pack = GenchSchedule.parse(
        jsonEncode({
          'start': '2026-09-07',
          'cells': [
            {'day': 2, 'text': '示例课\n1001\n(1~16周) (1-2节 8:20-9:50) 一教101 张老师'},
          ],
        }),
      );
      expect((await gateway.openGench(studentId: id, pack: pack)).ok, isTrue);
    }

    Future<GenchInbox> save(List<GenchNotice> items, {bool sync = true}) =>
        gateway.saveGenchNotices(
          items,
          expectedGeneration: gateway.generation,
          sync: sync,
        );

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('gench-inbox-');
      now = DateTime.utc(2026, 10, 3);
      gateway = await open();
    });

    tearDown(() async {
      await gateway.close();
      await dir.delete(recursive: true);
    });

    test('v10 个人库升级建表，既有会话与课表不变', () async {
      await login();
      final db = await gateway.store.openAccount(gateway.activeIdentity!);
      final file = db.databasePath;
      await db.close();
      await gateway.close();
      final old = await databaseFactory.openDatabase(file);
      try {
        await old.execute('DROP TABLE gench_notice_sync');
        await old.execute('DROP TABLE gench_notice');
        await old.setVersion(10);
      } finally {
        await old.close();
      }
      gateway = await open();
      expect((await gateway.restoreSession()).ok, isTrue);
      expect(gateway.activeIdentity!.loginId, first);
      expect((await gateway.listTerms()).data, hasLength(1));
      expect((await gateway.readGenchNotices()).items, isEmpty);
      expect((await save([_c])).items.single.id, _c.id);
    });

    test('会话与库所有者不符时拒绝读写，修复后仍为原始记录', () async {
      await login();
      final body = '正文' * 5000;
      await save([_a.copyWith(body: body)]);
      final db = await gateway.store.openAccount(gateway.activeIdentity!);
      try {
        final session = await db.readSession();
        await db.clearSession();
        await expectLater(gateway.readGenchNotices(), throwsStateError);
        await expectLater(save([_c]), throwsStateError);
        await db.writeSession(session!);
        expect((await gateway.readGenchNotices()).items.single.body, body);
      } finally {
        await db.close();
      }
    });

    test('同日保持网页顺序，刷新合并且不回退已读、正文，重启后仍在', () async {
      await login();
      final AccountAccess account = gateway;
      expect((await account.readGenchNotices()).syncedAt, isNull);
      final snapshot = await save([_a, _c, _b, _a]);
      expect(snapshot.items.map((item) => item.id), [_c.id, _b.id, _a.id]);
      expect(snapshot.items.last.read, isFalse);
      expect(snapshot.syncedAt, now);
      expect(() => snapshot.items.clear(), throwsUnsupportedError);
      now = now.add(const Duration(hours: 1));
      final opened = await save([
        _b.copyWith(read: true, body: '公告正文'),
      ], sync: false);
      expect(opened.syncedAt, snapshot.syncedAt);
      expect(opened.items[1].body, '公告正文');
      final refreshed = await save([_b]);
      expect(refreshed.syncedAt, now);
      expect(refreshed.items, hasLength(3));
      expect(refreshed.items.map((item) => item.id), [_b.id, _c.id, _a.id]);
      await gateway.close();
      gateway = await open();
      expect((await gateway.restoreSession()).ok, isTrue);
      final restored = await gateway.readGenchNotices();
      expect(restored.syncedAt, now);
      expect(restored.items.first.read, isTrue);
      expect(restored.items.first.body, '公告正文');
    });

    test('整表跨状态同名冲突：旧已读正文只迁给已读项，重启和本地读单条保持身份', () async {
      await login();
      const unread = GenchNotice(
        title: '讲座',
        source: '示例学院',
        date: '',
        read: false,
      );
      final read = unread.copyWith(read: true);
      await save([read.copyWith(body: '旧已读正文')]);
      final split = await save([read, unread]);
      expect(split.items, hasLength(2));
      final twin = split.items.first;
      expect(twin.readTwin, isTrue);
      expect(twin.id, 'read:${unread.id}');
      expect(twin.rowKey, unread.id);
      expect(twin.body, '旧已读正文');
      expect(split.items.last.id, unread.id);
      expect(split.items.last.readTwin, isFalse);
      expect(split.items.last.read, isFalse);
      expect(split.items.last.body, isEmpty);

      await gateway.close();
      gateway = await open();
      expect((await gateway.restoreSession()).ok, isTrue);
      final restored = await gateway.readGenchNotices();
      expect(restored.items.first.id, twin.id);
      expect(restored.items.first.copyWith(body: '已读详情').id, twin.id);
      await save([restored.items.first.copyWith(body: '已读详情')], sync: false);
      await save([unread.copyWith(read: true, body: '新读详情')], sync: false);
      // 下一次列表两条同名、同状态，顺序或正文均不能用来猜测身份。
      final refreshed = await save([
        read.copyWith(body: '不确定一'),
        read.copyWith(body: '不确定二'),
      ]);
      expect(refreshed.items, hasLength(2));
      expect(refreshed.items.every((item) => item.read), isTrue);
      expect(
        {for (final item in refreshed.items) item.id: item.body},
        {unread.id: '新读详情', twin.id: '已读详情'},
      );
    });

    test('第一次同步即有跨状态同名：两个选项卡顺序变化时分别匹配，同状态重复仍去重', () async {
      await login();
      final read = _a.copyWith(read: true);
      final first = await save([_a, read, _a, read]);
      expect(first.items.map((item) => item.readTwin), [false, true]);
      expect(first.items.first.id, _a.rowKey);
      await save([first.items.last.copyWith(body: '已读公告')], sync: false);
      final next = await save([read, _a]);
      expect(next.items.map((item) => item.readTwin), [true, false]);
      expect(next.items.first.body, '已读公告');
      expect(next.items.last.body, isEmpty);
      expect(next.items.last.read, isFalse);
    });

    test('拒绝未登录和共享账号；切换、重新登录、退出后旧世代不能写入', () async {
      await expectLater(gateway.readGenchNotices(), throwsStateError);
      await expectLater(save([_a]), throwsStateError);
      expect((await gateway.openGench()).ok, isTrue);
      await expectLater(gateway.readGenchNotices(), throwsStateError);
      await expectLater(save([_a]), throwsStateError);
      await login();
      final generation = gateway.generation;
      await save([_a.copyWith(body: '甲的正文', read: true)]);
      Future<GenchInbox> stale() => gateway.saveGenchNotices(
        [_c],
        expectedGeneration: generation,
        sync: false,
      );
      await login(second);
      await expectLater(stale(), throwsStateError);
      final other = await gateway.readGenchNotices();
      expect(other.items, isEmpty);
      expect(other.syncedAt, isNull);
      await save([_a]);
      expect((await gateway.readGenchNotices()).items.single.read, isFalse);
      await login();
      await expectLater(stale(), throwsStateError);
      expect((await gateway.readGenchNotices()).items.single.body, '甲的正文');
      await gateway.logout();
      await expectLater(stale(), throwsStateError);
      await expectLater(gateway.readGenchNotices(), throwsStateError);
    });

    test('同时写入正文和已读不相互覆盖，非同步操作不伪造同步时间', () async {
      await login();
      await Future.wait([
        save([_a.copyWith(body: '正文')], sync: false),
        save([_a.copyWith(read: true)], sync: false),
      ]);
      final inbox = await gateway.readGenchNotices();
      expect(inbox.syncedAt, isNull);
      expect(inbox.items.single.body, '正文');
      expect(inbox.items.single.read, isTrue);
    });

    test('整批失败保留旧资料与同步时间，空列表只更新时间', () async {
      await login();
      await save([_a]);
      final oldTime = now;
      now = now.add(const Duration(hours: 2));
      for (final invalid in [
        GenchNotice(title: '超长来源', date: '', source: 'x' * 161, read: false),
        const GenchNotice(title: ' ', date: '2026-01-01', read: false),
        const GenchNotice(title: '无效日期', date: '2026-02-29', read: false),
        _b.copyWith(body: 'x' * 65537),
      ]) {
        await expectLater(save([_c, invalid]), throwsStateError);
        final previous = await gateway.readGenchNotices();
        expect(previous.items.single.id, _a.id);
        expect(previous.syncedAt, oldTime);
      }
      final empty = await save([]);
      expect(empty.items.single.id, _a.id);
      expect(empty.syncedAt, now);
    });

    test('无日期同标题按来源隔离；同日、无日期超过上限时新列表优先且顺序稳定', () async {
      await login();
      for (final date in ['2026-11-20', '']) {
        GenchNotice entry(int n) =>
            GenchNotice(title: '相同标题', source: '部门$n', date: date, read: false);
        await save(List.generate(100, entry));
        final latest = await save([
          entry(102),
          entry(101),
          entry(0),
          entry(102),
        ]);
        expect(latest.items, hasLength(100));
        expect(latest.items.first.date, date);
        expect(latest.items.take(4).map((item) => item.source), [
          '部门102',
          '部门101',
          '部门0',
          '部门1',
        ]);
        await save([entry(101).copyWith(read: true, body: '正文')], sync: false);
        final stored = await gateway.readGenchNotices();
        expect(stored.items.first.read, isFalse);
        expect(stored.items.first.body, isEmpty);
        expect(stored.items[1].source, '部门101');
        expect(stored.items[1].read, isTrue);
        expect(stored.items[1].body, '正文');
        final refreshed = await save([entry(101), entry(102)]);
        expect(refreshed.items.first.body, '正文');
        expect(refreshed.items.first.read, isTrue);
        expect(refreshed.items.last.source, '部门97');
      }
    });

    test('仅保留最新 100 条，旧公告后到也不会挤掉较新的', () async {
      await login();
      final items = List.generate(
        103,
        (index) => GenchNotice(
          title: '公告 $index',
          date: DateTime.utc(
            2026,
            1,
            index + 1,
          ).toIso8601String().split('T').first,
          read: false,
        ),
      );
      await save(items);
      final result = await save(items.take(3).toList());
      expect(result.items, hasLength(100));
      expect(result.items.first.title, '公告 102');
      expect(result.items.last.title, '公告 3');
      expect((await gateway.readGenchNotices()).items, hasLength(100));
    });
  });
}

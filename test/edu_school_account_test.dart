import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:superxd/app_services.dart';
import 'package:superxd/app_background_sync.dart';
import 'package:superxd/application/edu_schools.dart';
import 'package:superxd/domain/auto_sync.dart';
import 'package:superxd/domain/campus_gateway.dart';
import 'package:superxd/domain/edu_adapter.dart';
import 'package:superxd/domain/gench_schedule.dart';
import 'package:superxd/domain/school_profile.dart';
import 'package:superxd/domain/schedule_store.dart';
import 'package:superxd/edu/edu_adapters.dart';
import 'package:superxd/edu/builtin_schools.dart';
import 'package:superxd/gateway/account_gateway.dart';
import 'package:superxd/gateway/account_access.dart';
import 'package:superxd/local/account_store.dart';
import 'package:superxd/local/credential_store.dart';

const _term = TermRef(xn: '2026', xq: '0', label: '合成学期');
const _autumn = TermRef(xn: '2025', xq: '0', label: '2025-2026学年第一学期');
const _spring = TermRef(xn: '2025', xq: '1', label: '2025-2026学年第二学期');
const _studentA = '00000101', _studentB = '00000102';

GenchSchedule _schedule(String name) => GenchSchedule.parse(jsonEncode({
  'start': '2026-09-07',
  'cells': [{'day': 2, 'text': '$name\n1001\n(1~16周) (1-2节 8:20-9:50) 一教101 张老师'}],
}));

GradesView _grades(TermRef term, {int score = 79, String name = '示例课', bool empty = false, String id = ''}) =>
    GradesView(
      term: term,
      student: SessionView(loginId: id, name: '', className: ''),
      empty: empty,
      message: '',
      effective: [
        if (!empty) GradeCourse(courseCode: 'X', courseName: name, credit: 2, score: score),
      ],
      original: const [],
      summaryScope: 'overall',
      summary: const GradeSummary(earnedCredit: null, gpa: 3.2, averageScore: null, weightedAverage: null),
    );

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  late Directory directory;
  late AccountStore store;
  late EduSchools schools;
  late AccountGateway gateway;
  final made = <SchoolProfile>[];
  final logins = <String>[];
  final queried = <String>[];
  var expired = false;
  _FakeAdapter adapter(SchoolProfile school) {
    made.add(school);
    return _FakeAdapter(
      school,
      onLogin: () => logins.add(school.origin),
      onQuery: () {
        queried.add(school.origin);
        if (expired) {
          expired = false;
          throw const EduAdapterException(
            EduFailure.sessionExpired,
            'synthetic expired',
          );
        }
      },
    );
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('school-accounts-');
    made.clear();
    logins.clear();
    queried.clear();
    expired = false;
    store = await AccountStore.open(directory: '${directory.path}/databases');
    schools = await openEduSchools(directory, store, appBuild: 51);
    gateway = AccountGateway(
      schoolBindingGuard: schools.withSchoolBinding,
      store: store,
      credentials: _Credentials(),
      adaptersFactory: () => EduAdapters(
        schools: schools.profiles,
        factories: {'builtin.kingo': adapter},
      ),
    );
  });
  tearDown(() async {
    await gateway.close();
    schools.dispose();
    await directory.delete(recursive: true);
  });

  test('建桥直登：发布新账号前首存，重复登录幂等，拒绝未确认覆盖及过期确认', () async {
    GenchSchedule sample(String name) => GenchSchedule.parse(jsonEncode({
      'start': '2026-09-07',
      'cells': [{'day': 2, 'text': '$name\n1001\n(1~16周) (1-2节 8:20-9:50) 一教101 张老师'}],
    }));
    final first = sample('示例甲'), second = sample('示例乙');
    final scope = ScheduleScope.term(first.term);
    final seen = <String?>[];
    gateway.addListener(() {
      if (gateway.isGenchLocal) seen.add(gateway.peekSchedule(scope)?.courses.firstOrNull?.courseName);
    });
    expect((await gateway.openGench(pack: first)).ok, isTrue);
    expect(seen, ['示例甲']);
    expect((await gateway.openGench(pack: first)).ok, isTrue);
    expect((await gateway.listScheduleRevisions(first.term)).data, hasLength(1));
    final version = gateway.generation;
    final conflict = await gateway.openGench(pack: second);
    expect(conflict.ok, isFalse);
    final originalId = (await gateway.readSchedule(scope)).data!.revisionId!;
    expect(conflict.error!.detail, originalId);
    expect((await gateway.openGench(pack: second, expectedRevisionId: 'stale')).ok, isFalse);
    expect(gateway.generation, version);
    expect((await gateway.readSchedule(scope)).data!.courses.single.courseName, '示例甲');
    expect((await gateway.openGench(pack: second, expectedRevisionId: originalId)).ok, isTrue);
    expect(seen.last, '示例乙');
    expect((await gateway.listScheduleRevisions(first.term)).data, hasLength(2));
    expect(logins, isEmpty);
  });

  test('建桥本机课表：无需凭据、整份写入、拒绝过期预览、重启恢复', () async {
    final school = schools.search('gench').single.profile;
    expect(school.name, '上海建桥学院');
    expect(schools.search('建桥').single.profile.id, school.id);
    expect(schools.addableSystems.any((s) => s.adapterId == school.adapterId), isFalse);
    expect((await gateway.login('demo','demo',schoolId: school.id)).ok, isFalse);
    final pack = GenchSchedule.parse(jsonEncode({
      'start': '2026-09-07',
      'cells': [{'day': 2, 'text': '示例课\n1001\n(1~16周) (1-2节 8:20-9:50) 一教101 张老师'}],
    }));
    expect((await gateway.importGench(pack, expectedRevisionId: null, expectedGeneration: gateway.generation)).ok, isFalse);
    expect((await gateway.openGench()).ok, isTrue);
    expect(await gateway.isRemembered(), isFalse);
    expect((await gateway.listTerms()).data, isEmpty);
    final generation = gateway.generation;
    final saved = await gateway.importGench(pack, expectedRevisionId: null, expectedGeneration: generation);
    expect(saved.ok, isTrue, reason: saved.error?.message);
    expect((await gateway.importGench(pack, expectedRevisionId: null, expectedGeneration: generation)).ok, isFalse);
    expect((await gateway.importGench(pack, expectedRevisionId: saved.data!.id, expectedGeneration: generation)).ok, isTrue);
    expect((await gateway.listScheduleRevisions(pack.term)).data, hasLength(1));
    await gateway.close();
    store = await AccountStore.open(directory: '${directory.path}/databases');
    gateway = AccountGateway(store: store, adaptersFactory: () => eduAdaptersOf(schools));
    expect((await gateway.restoreSession()).ok, isTrue);
    expect(gateway.activeSchool!.id, school.id);
    expect((await gateway.listTerms()).data!.first.label, pack.term.label);
    final view = (await gateway.readSchedule(ScheduleScope.term(pack.term))).data!;
    expect(view.termStartDate, pack.start);
    expect(view.courses.single.courseName, '示例课');
    expect((await gateway.readBells(pack.term)).data!.periods[4].start, '12:45');
    expect(logins, isEmpty);
  });

  test('建桥个人账号：课表与成绩同时导入，分学号恢复，单独更新不串库', () async {
    final pack = _schedule('示例甲课');
    final scope = ScheduleScope.term(pack.term);
    final opened = await gateway.openGench(
      pack: pack, studentId: _studentA, gradeViews: [_grades(_autumn), _grades(_spring)],
      expectedGeneration: gateway.generation,
    );
    expect(opened.ok, isTrue, reason: opened.error?.message);
    expect(gateway.activeIdentity!.loginId, _studentA);
    expect((await gateway.listTerms()).data!.single.key, pack.term.key);
    expect(gateway.peekGrades(_autumn)!.view.effective.single.score, 79);
    final firstStamp = gateway.peekGrades(_autumn)!.fetchedAt;
    final firstGeneration = gateway.generation;
    final other = await gateway.openGench(
      pack: _schedule('示例乙课'), studentId: _studentB, gradeViews: [_grades(_spring, score: 60)],
    );
    expect(other.ok, isTrue, reason: other.error?.message);
    expect(gateway.activeIdentity!.loginId, _studentB);
    expect((await gateway.listGenchGradeTerms()).data!.single.key, _spring.key);
    expect((await gateway.readGrades(_autumn)).data!.cached, isFalse);
    expect(gateway.peekGrades(_spring)!.view.effective.single.score, 60);
    for (final studentId in [null, _studentA]) {
      final rejected = await gateway.importGenchGrades(
        [_grades(_spring, score: 88)], studentId: studentId, expectedGeneration: gateway.generation,
      );
      expect(rejected.ok, isFalse);
    }
    expect((await gateway.importGenchGrades(
      [_grades(_spring)], studentId: _studentB, expectedGeneration: firstGeneration,
    )).ok, isFalse);
    expect(gateway.peekGrades(_spring)!.view.effective.single.score, 60);
    expect((await gateway.openGench(pack: pack, studentId: _studentA)).ok, isTrue);
    expect(gateway.peekGrades(_autumn)!.fetchedAt, firstStamp);
    expect(gateway.peekGradeYear(_spring.xn), hasLength(2));
    final changed = await gateway.importGenchGrades(
      [_grades(_autumn, score: 96)], studentId: _studentA, expectedGeneration: gateway.generation,
    );
    expect(changed.data, 1, reason: changed.error?.message);
    await gateway.close();
    store = await AccountStore.open(directory: '${directory.path}/databases');
    gateway = AccountGateway(store: store, adaptersFactory: () => eduAdaptersOf(schools));
    expect((await gateway.restoreSession()).ok, isTrue);
    expect(gateway.activeIdentity!.loginId, _studentA);
    expect((await gateway.listGenchGradeTerms()).data!.single.label, _autumn.label);
    expect((await gateway.readGrades(_spring)).data!.cached, isFalse);
    expect(gateway.peekGrades(_autumn)!.view.effective.single.score, 96);
    expect(gateway.peekGrades(_autumn)!.fetchedAt, changed.fetchedAt);
    expect((await gateway.readGradeYear(_autumn.xn)).data!.single.summaryScope, 'overall');
    expect((await gateway.readSchedule(scope)).data!.courses.single.courseName, '示例甲课');
    expect((await gateway.listTerms()).data!.single.key, pack.term.key);
    expect(queried, isEmpty);
  });

  test('建桥个人账号：成绩写入失败或课表修订过期，整份回滚；课表不变也能刷新成绩', () async {
    final original = _schedule('原课'), changed = _schedule('新课');
    final scope = ScheduleScope.term(original.term);
    expect((await gateway.openGench(pack: original, studentId: _studentA, gradeViews: [_grades(_autumn)])).ok, isTrue);
    final revision = (await gateway.readSchedule(scope)).data!.revisionId!;
    Future<GatewayResult<RevisionView>> savePair(GenchSchedule pack, String id) => gateway.importGench(
      pack, studentId: _studentA, gradeViews: [_grades(_autumn, score: 99), _grades(_spring)],
      expectedRevisionId: id, expectedGeneration: gateway.generation,
    );
    expect((await savePair(changed, 'stale')).ok, isFalse);
    final offline = await gateway.importGench(changed,
      expectedGeneration: gateway.generation, expectedRevisionId: revision);
    expect(offline.ok, isFalse);
    final stale = await gateway.openGench(pack: original, studentId: _studentB,
      expectedGeneration: gateway.generation - 1);
    expect(stale.ok, isFalse);
    expect(gateway.activeIdentity!.loginId, _studentA);
    final key = store.keyOf(gateway.activeIdentity!);
    final raw = await openDatabase('${directory.path}/databases/accounts/$key.db', singleInstance: false);
    try {
      await raw.execute("CREATE TRIGGER fail_grade BEFORE INSERT ON grades_cache WHEN NEW.xq='1' BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END");
      final failed = await savePair(changed, revision);
      expect(failed.ok, isFalse);
      expect((await raw.query('grades_cache')).single['xq'], '0');
      expect((await gateway.readSchedule(scope)).data!.courses.single.courseName, '原课');
      expect((await gateway.listScheduleRevisions(original.term)).data, hasLength(1));
      expect(gateway.peekGrades(_autumn)!.view.effective.single.score, 79);
      expect(gateway.peekGrades(_spring), isNull);
      await raw.execute('DROP TRIGGER fail_grade');
    } finally {
      await raw.close();
    }
    await gateway.logout();
    expect((await gateway.openGench(pack: original, studentId: _studentA)).ok, isTrue);
    expect(gateway.peekGrades(_autumn)!.view.effective.single.score, 79);
    final updated = await savePair(original, revision);
    expect(updated.ok, isTrue, reason: updated.error?.message);
    expect(updated.data!.id, revision);
    expect(gateway.peekGrades(_autumn)!.view.effective.single.score, 99);
    expect((await gateway.listGenchGradeTerms()).data, hasLength(2));
    expect((await gateway.listScheduleRevisions(original.term)).data, hasLength(1));
  });

  test('建桥联合同步：学期缺失或替换旧学期时整份拒绝，登录也透传错误', () async {
    final original = _schedule('原课');
    final scope = ScheduleScope.term(original.term);
    expect((await gateway.openGench(
      pack: original, studentId: _studentA, gradeViews: [_grades(_autumn), _grades(_spring)],
    )).ok, isTrue);
    final generation = gateway.generation;
    final revision = (await gateway.readSchedule(scope)).data!.revisionId;
    final incomplete = await gateway.openGench(
      pack: original, studentId: _studentA, gradeViews: [_grades(_spring, score: 99)],
    );
    expect(incomplete.error?.code, 'GRADE_DATA_INVALID');
    expect(incomplete.error?.message, '成绩单学期不全，请重试或在成绩页单独刷新');
    expect(gateway.generation, generation);
    final wrongTerm = await gateway.importGench(
      _schedule('新课'), studentId: _studentA, gradeViews: [_grades(_spring), _grades(_term)],
      expectedRevisionId: revision, expectedGeneration: generation,
    );
    expect(wrongTerm.error?.code, 'GRADE_DATA_INVALID');
    expect((await gateway.readSchedule(scope)).data!.revisionId, revision);
    expect(gateway.peekGrades(_spring)!.view.effective.single.score, 79);
    expect((await gateway.listGenchGradeTerms()).data!.map((t) => t.key), [_spring.key, _autumn.key]);
  });

  test('建桥旧共享账号：整份替换本次登录的内存快照，不改课表，重启无成绩', () async {
    final pack = GenchSchedule.parse(jsonEncode({
      'start': '2026-09-07',
      'cells': [{'day': 2, 'text': '示例课\n1001\n(1~16周) (1-2节 8:20-9:50) 一教101 张老师'}],
    }));
    expect((await gateway.openGench(pack: pack)).ok, isTrue);
    final AccountAccess account = gateway;
    final generation = account.generation;
    final scope = ScheduleScope.term(pack.term);
    final revision = (await account.readSchedule(scope)).data!.revisionId;
    final combined = await account.importGench(
      _schedule('未确认新课'), gradeViews: [_grades(_autumn)],
      expectedRevisionId: revision, expectedGeneration: generation,
    );
    expect(combined.ok, isFalse);
    final before = (await account.readGrades(_spring)).data!;
    expect(before.cached, isFalse);
    expect((await account.listGenchGradeTerms()).data, isEmpty);
    expect((await account.readGradeYear(_spring.xn)).data, isEmpty);
    var notices = 0;
    account.scheduleChanges.addListener(() => notices++);
    final autumn = _grades(_autumn);
    final result = await account.importGenchGrades([_grades(_spring), autumn], expectedGeneration: generation);
    autumn.effective.clear();
    expect(result.data, 2, reason: result.error?.message);
    expect((await account.listGenchGradeTerms()).data!.map((t) => t.label), [_spring.label, _autumn.label]);
    final year = (await account.readGradeYear(_spring.xn)).data!;
    expect(year.map((row) => row.term.label), [_autumn.label, _spring.label]);
    expect(year.every((row) => row.cached && row.effectiveCount == 1 && row.fetchedAt == result.fetchedAt), isTrue);
    expect(gateway.peekGradeYear(_spring.xn)!.first.summaryScope, 'overall');
    expect(gateway.peekGrades(_autumn)!.view.effective.single.score, 79);
    expect((await account.readGrades(_autumn)).data!.summary!.gpa, 3.2);
    expect((await account.readGrades(_spring)).data!.effective.single.score, 79);
    expect(gateway.peekGrades(_spring)!.view.effective.single.score, 79);
    final changed = await account.importGenchGrades([_grades(_spring, score: 92)], expectedGeneration: generation);
    expect(changed.data, 1);
    expect((await account.readGrades(_spring)).data!.effective.single.score, 92);
    expect((await account.readGrades(_autumn)).data!.cached, isFalse);
    expect(gateway.peekGrades(_autumn), isNull);
    expect(gateway.peekGradeYear(_spring.xn)!.single.term.key, _spring.key);
    expect((await account.listTerms()).data!.single.label, pack.term.label);
    expect((await account.readSchedule(scope)).data!.revisionId, revision);
    expect(notices, 0);
    expect(account.generation, generation);
    await gateway.close();
    store = await AccountStore.open(directory: '${directory.path}/databases');
    gateway = AccountGateway(store: store, adaptersFactory: () => eduAdaptersOf(schools));
    expect((await gateway.restoreSession()).ok, isTrue);
    expect((await gateway.listGenchGradeTerms()).data, isEmpty);
    expect((await gateway.readGrades(_spring)).data!.cached, isFalse);
    expect((await gateway.readSchedule(scope)).data!.termStartDate, pack.start);
    expect(queried, isEmpty);
  });

  test('建桥成绩：拒绝账号变化、空成绩、重复学期或无效课程，保留旧缓存', () async {
    Future<GatewayResult<int>> save(List<GradesView> views) =>
        gateway.importGenchGrades(views, expectedGeneration: gateway.generation);
    expect((await save([_grades(_spring)])).ok, isFalse);
    expect((await gateway.openGench()).ok, isTrue);
    final generation = gateway.generation;
    expect((await save([_grades(_spring)])).ok, isTrue);
    for (final invalid in <List<GradesView>>[
      [],
      [_grades(_spring, empty: true)],
      [_grades(_spring, score: 100), _grades(_spring)],
      [_grades(_spring, score: 100), _grades(_autumn, name: ' ')],
      [_grades(const TermRef(xn: 'bad', xq: '0'))],
      [_grades(const TermRef(xn: '2026', xq: '2'))],
      [_grades(_autumn, id: 'synthetic')],
      [for (var i = 0; i < 33; i++) _grades(TermRef(xn: (2000 + i).toString(), xq: '0'))],
    ]) {
      expect((await save(invalid)).error!.code, 'GRADE_DATA_INVALID');
    }
    expect((await gateway.listTerms()).data, isEmpty);
    expect((await gateway.readGrades(_spring)).data!.effective.single.score, 79);
    expect((await gateway.listGenchGradeTerms()).data!.single.key, _spring.key);
    expect((await gateway.login('synthetic', 'synthetic')).ok, isTrue);
    expect((await save([_grades(_spring)])).error!.code, 'ACCOUNT_CHANGED');
    expect((await gateway.listGenchGradeTerms()).ok, isFalse);
    expect((await gateway.readGrades(_spring)).data!.cached, isFalse);
    expect((await gateway.openGench()).ok, isTrue);
    final stale = await gateway.importGenchGrades([_grades(_spring, score: 100)], expectedGeneration: generation);
    expect(stale.error!.code, 'ACCOUNT_CHANGED');
    expect((await gateway.readGrades(_spring)).data!.cached, isFalse);
    expect((await gateway.listGenchGradeTerms()).data, isEmpty);
  });

  test('建桥成绩：不落盘；课表写入不丢成绩，同一账号重新登录或退出均清空', () async {
    expect((await gateway.openGench()).ok, isTrue);
    final generation = gateway.generation;
    expect((await gateway.importGenchGrades([_grades(_autumn)], expectedGeneration: generation)).ok, isTrue);
    final key = store.keyOf(gateway.activeIdentity!);
    final raw = await openDatabase('${directory.path}/databases/accounts/$key.db', singleInstance: false);
    try {
      expect(await raw.query('grades_cache'), isEmpty);
    } finally {
      await raw.close();
    }
    expect((await gateway.setTermStart(_term, '2026-09-07')).ok, isTrue);
    expect(gateway.peekGrades(_autumn)!.view.effective.single.score, 79);
    expect((await gateway.openGench()).ok, isTrue);
    expect(gateway.peekGrades(_autumn), isNull);
    expect((await gateway.listGenchGradeTerms()).data, isEmpty);
    expect((await gateway.importGenchGrades([_grades(_spring)], expectedGeneration: gateway.generation)).ok, isTrue);
    await gateway.logout();
    expect(gateway.peekGrades(_spring), isNull);
    expect((await gateway.openGench()).ok, isTrue);
    expect((await gateway.listGenchGradeTerms()).data, isEmpty);
  });

  test('通过AccountAccess选择学校，绑定与来源正确，同学号的两份课表和库互不可见', () async {
    final first = (await schools.addCustom(
      'builtin.kingo',
      '合成甲',
      'https://first.example',
    )).entry!.profile;
    final second = (await schools.addCustom(
      'builtin.kingo',
      '合成乙',
      'https://second.example',
    )).entry!.profile;
    final AccountAccess access = gateway;
    expect(
      (await access.loginRemembered(
        'same',
        'synthetic',
        remember: true,
        schoolId: first.id,
      )).ok,
      true,
    );
    expect(access.activeAdapterBinding!.schoolId, first.id);
    expect(access.activeSchool!.name, '合成甲');
    expect(access.activeIdentity!.source, first.origin);
    final keyA = store.keyOf(access.activeIdentity!);
    expect(
      (await gateway.syncSchedule(_term)).data!.courses.single.courseName,
      '合成甲',
    );
    expect(
      (await access.login('same', 'synthetic', schoolId: second.id)).ok,
      true,
    );
    final keyB = store.keyOf(access.activeIdentity!);
    expect(keyA, isNot(keyB));
    expect(
      (await gateway.readSchedule(const ScheduleScope.term(_term)))
          .data!
          .courses,
      isEmpty,
    );
    expect(
      (await gateway.syncSchedule(_term)).data!.courses.single.courseName,
      '合成乙',
    );
    expect(
      (await access.login('same', 'synthetic', schoolId: first.id)).ok,
      true,
    );
    expect(
      (await gateway.readSchedule(const ScheduleScope.term(_term)))
          .data!
          .courses
          .single
          .courseName,
      '合成甲',
    );
    expect(
      File('${directory.path}/databases/accounts/$keyA.db').existsSync(),
      true,
    );
    expect(
      File('${directory.path}/databases/accounts/$keyB.db').existsSync(),
      true,
    );
    final blocked = await schools.removeCustom(first.id);
    expect(blocked.accountsUsing, 1);
    expect(blocked.removed, false);
    await gateway.logout();
    expect(
      (await schools.removeCustom(first.id)).accountsUsing,
      1,
      reason: '退出仍保留账号索引绑定',
    );
    expect((await access.login('legacy', 'synthetic')).ok, true);
    expect(access.activeSchool!.id, builtinKingoSchool.id);
  });

  test('验证码续提交仍使用发起时的学校，上次选择不改正在认证的适配', () async {
    final first = (await schools.addCustom('builtin.kingo', '验证码甲', 'https://captcha-a.example')).entry!.profile;
    final second = (await schools.addCustom('builtin.kingo', '验证码乙', 'https://captcha-b.example')).entry!.profile;
    expect((await gateway.loginRemembered('same', 'captcha', remember: true, schoolId: first.id)).needsInput, 'captcha');
    await schools.rememberLoginSchool(second.id);
    expect((await gateway.submitLoginCaptcha('accepted')).ok, true);
    expect(gateway.activeAdapterBinding!.schoolId, first.id);
    expect(logins, [first.origin, first.origin]);
    expect(schools.loginSchool.profile.id, second.id);
  });

  test('v2索引补学校索引，统计包含非活动账号且查询走索引', () async {
    await gateway.close();
    final filename = '${directory.path}/databases/account_index.db';
    final old = await openDatabase(filename, singleInstance: false);
    await old.execute('DROP INDEX account_school_binding');
    await old.setVersion(2);
    await old.close();
    store = await AccountStore.open(directory: '${directory.path}/databases');
    gateway = AccountGateway(store: store);
    final raw = await openReadOnlyDatabase(filename, singleInstance: false);
    final plan = await raw.rawQuery('EXPLAIN QUERY PLAN SELECT COUNT(*) FROM account WHERE school_id = ?', ['synthetic']);
    expect(plan.map((row) => row['detail']).join(), contains('account_school_binding'));
    await raw.close();
    expect(await store.bindingCountForSchool('synthetic'), 0);
  });

  test('重启先读学校文件再同步造适配；自动重登仍是同一学校且只重放一次', () async {
    final custom = (await schools.addCustom(
      'builtin.kingo',
      '合成',
      'https://custom.example/base',
    )).entry!.profile;
    expect(
      (await gateway.loginRemembered(
        'same',
        'synthetic',
        remember: true,
        schoolId: custom.id,
      )).ok,
      true,
    );
    expired = true;
    expect((await gateway.syncSchedule(_term)).ok, true);
    expect(logins, [custom.origin, custom.origin]);
    expect(queried, [custom.origin, custom.origin]);
    await gateway.close();
    schools.dispose();
    store = await AccountStore.open(directory: '${directory.path}/databases');
    schools = await openEduSchools(directory, store, appBuild: 51);
    gateway = AccountGateway(
      schoolBindingGuard: schools.withSchoolBinding,
      store: store,
      adaptersFactory: () => EduAdapters(
        schools: schools.profiles,
        factories: {'builtin.kingo': adapter},
      ),
    );
    final before = logins.length;
    expect((await gateway.restoreSession()).ok, true);
    expect(logins.length, before);
    expect(made.last.id, custom.id);
    expect(made.last.origin, custom.origin);
    expect(gateway.activeSchool!.name, '合成');
    expect(
      (await gateway.readSchedule(const ScheduleScope.term(_term)))
          .data!
          .courses
          .single
          .courseName,
      '合成',
    );
  });

  test('后台入口使用前台同一加载函数，按自填绑定同步并记录结果', () async {
    final custom = (await schools.addCustom(
      'builtin.kingo',
      '后台合成',
      'https://background.example',
    )).entry!.profile;
    await gateway.login('same', 'synthetic', schoolId: custom.id);
    await gateway.saveAutoSyncSetting(
      const AutoSyncSetting(
        enabled: true,
        years: {'2026'},
        contents: {SyncContent.schedule},
      ),
    );
    await File('${directory.path}/legal_notice.json')
        .writeAsString('{"agreedRevision":18,"seenRevision":18}');
    await gateway.close();
    await headlessAutoSync(
      DateTime.now().add(const Duration(seconds: 20)),
      support: directory,
      openGateway: () async {
        final backgroundStore = await AccountStore.open(
          directory: '${directory.path}/databases',
        );
        final backgroundSchools = await openEduSchools(
          directory,
          backgroundStore,
          appBuild: 51,
        );
        return AccountGateway(
          schoolBindingGuard: backgroundSchools.withSchoolBinding,
          store: backgroundStore,
          adaptersFactory: () => EduAdapters(
            schools: backgroundSchools.profiles,
            factories: {'builtin.kingo': adapter},
          ),
        );
      },
    );
    store = await AccountStore.open(directory: '${directory.path}/databases');
    gateway = AccountGateway(
      schoolBindingGuard: schools.withSchoolBinding,
      store: store,
      adaptersFactory: () => EduAdapters(
        schools: schools.profiles,
        factories: {'builtin.kingo': adapter},
      ),
    );
    expect((await gateway.restoreLocalSession()).ok, true);
    expect(
      (await gateway.readSchedule(const ScheduleScope.term(_term)))
          .data!
          .courses
          .single
          .courseName,
      '后台合成',
    );
    expect((await gateway.readAutoSync()).data!.status.state, AutoSyncState.ok);
    expect(queried.last, custom.origin);
  });

  test('文件中的学校被删后仍读本机，联网报ADAPTER_UNAVAILABLE且不会回默认学校', () async {
    final custom = (await schools.addCustom(
      'builtin.kingo',
      '留存',
      'https://removed.example',
    )).entry!.profile;
    await gateway.login('same', 'synthetic', schoolId: custom.id);
    await gateway.syncSchedule(_term);
    await gateway.close();
    schools.dispose();
    await File('${directory.path}/edu_schools.json')
        .writeAsString('{"version":1,"custom":[]}');
    store = await AccountStore.open(directory: '${directory.path}/databases');
    schools = await openEduSchools(directory, store, appBuild: 51);
    gateway = AccountGateway(
      schoolBindingGuard: schools.withSchoolBinding,
      store: store,
      adaptersFactory: () => EduAdapters(
        schools: schools.profiles,
        factories: {'builtin.kingo': adapter},
      ),
    );
    final madeBefore = made.length;
    expect((await gateway.restoreSession()).ok, true);
    expect(made.length, madeBefore);
    expect(gateway.activeAdapterBinding!.schoolId, custom.id);
    expect(
      (await gateway.readSchedule(const ScheduleScope.term(_term)))
          .data!
          .courses
          .single
          .courseName,
      '留存',
    );
    expect(
      (await gateway.syncSchedule(_term)).error!.code,
      'ADAPTER_UNAVAILABLE',
    );
    expect(gateway.activeIdentity!.source, custom.origin);
    final generation = gateway.generation;
    expect(
      (await gateway.login(
        'same',
        'synthetic',
        schoolId: 'missing',
      )).error!.code,
      'ADAPTER_UNAVAILABLE',
    );
    expect(gateway.generation, generation);
  });
}

class _Credentials implements CredentialStore {
  final _values = <String, RememberedCredential>{};
  @override
  Future<RememberedCredential?> read(String key) async => _values[key];
  @override
  Future<void> write(String key, RememberedCredential value) async {
    _values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }
}

class _FakeAdapter implements EduAdapter {
  _FakeAdapter(this.school, {required this.onLogin, required this.onQuery});
  final void Function() onLogin, onQuery;
  @override
  final SchoolProfile school;
  @override
  String get version => '1';
  @override
  Set<EduCapability> get capabilities => EduCapability.values.toSet();
  String account = '';
  @override
  bool get canRefreshCaptcha => false;
  @override
  String exportSession() => jsonEncode({'account': account});
  @override
  void restoreSession(String snapshot) {
    account = (jsonDecode(snapshot) as Map)['account'] as String? ?? '';
  }

  @override
  void clearSession() {
    account = '';
  }

  @override
  void cancelRequests() {}
  @override
  void dispose() {}
  @override
  EduTerm term(TermRef stored) =>
      EduTerm(id: stored.key, name: stored.label, storage: stored);
  @override
  bool matchesGradeTerm(String label, EduTerm requested) =>
      label == requested.name;
  @override
  Future<EduLogin> login(
    String account,
    String password, {
    String captcha = '',
  }) async {
    onLogin();
    this.account = account;
    if (password == 'captcha' && captcha.isEmpty) return const EduLogin(captcha: CaptchaView(prompt: '合成验证码', hint: '', contentType: 'image/png', imageBase64: ''));
    return EduLogin(
      loginId: account,
      terms: [term(_term)],
      current: term(_term),
    );
  }

  @override
  Future<CaptchaView> refreshCaptcha() async =>
      throw const EduAdapterException(EduFailure.unsupported, '不支持');
  @override
  Future<EduProfile> fetchProfile() async =>
      EduProfile(loginId: account, current: term(_term));
  @override
  Future<EduTerms> listTerms() async =>
      EduTerms(terms: [term(_term)], current: term(_term));
  @override
  Future<EduSchedule> fetchSchedule(EduTerm term) async {
    onQuery();
    return EduSchedule(
      courses: [
        CourseRecord(
          courseCode: 'synthetic',
          courseName: school.name,
          sectionId: 'S',
          credit: 1,
          teacherName: '',
          meetings: [],
        ),
      ],
      empty: false,
    );
  }

  @override
  Future<EduGrades> fetchGrades(EduTerm term) async =>
      const EduGrades(effective: EduGradePage(courses: [], empty: true));
  @override
  Future<EduBells> fetchBells(EduTerm term) async =>
      const EduBells(periods: [], empty: true);
}

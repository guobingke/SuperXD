import 'package:flutter/foundation.dart';

import 'package:superxd/domain/account.dart';
import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/domain/gench_schedule.dart';
import 'package:superxd/domain/school_profile.dart';
import 'package:superxd/domain/schedule_store.dart';
import 'package:superxd/domain/campus_gateway.dart';
import 'package:superxd/domain/gateway_code.dart';
import 'package:superxd/domain/sync_record.dart';

// 账号生命周期属于应用层；页面不感知 SQLite 路径、教务客户端或 cookie。
abstract class AccountAccess extends ChangeNotifier implements CampusGateway {
  int get generation;
  SessionView? get activeSession;
  AccountIdentity? get activeIdentity;
  AccountAdapterBinding? get activeAdapterBinding => null;
  SchoolProfile? get activeSchool => null;
  bool get isGenchLocal => activeSchool?.adapterId == genchAdapterId;
  Future<GatewayResult<LoginView>> openGench({GenchSchedule? pack, String? expectedRevisionId,
      String? studentId, List<GradesView>? gradeViews, int? expectedGeneration}) async => _unsupportedLocal();
  Future<GatewayResult<RevisionView>> importGench(GenchSchedule pack, {required String? expectedRevisionId,
      required int expectedGeneration, String? studentId, List<GradesView>? gradeViews}) async => _unsupportedLocal();
  Future<GatewayResult<int>> importGenchGrades(List<GradesView> views, {required int expectedGeneration, String? studentId}) async => _unsupportedLocal();
  Future<GatewayResult<List<TermRef>>> listGenchGradeTerms() async => _unsupportedLocal();
  Future<GenchInbox> readGenchNotices() async => throw UnsupportedError('建桥公告不可用');
  Future<GenchInbox> saveGenchNotices(List<GenchNotice> items,
      {required int expectedGeneration, required bool sync}) async => throw UnsupportedError('建桥公告不可用');
  GatewayResult<T> _unsupportedLocal<T>() => GatewayResult(ok: false, source: 'local', fetchedAt: '', error: const GatewayError(code: GatewayCode.adapterUnavailable, message: '本机课表不可用'));
  @override
  Future<GatewayResult<LoginView>> login(String account, String password, {String? schoolId});
  // 学期、课表、作息、开学日或提醒设置在本机写入成功后通知；课前提醒据此重新对账。
  Listenable get scheduleChanges => const _NoChanges();
  // 同步记录的默认实现（不接本机库的替身用）：记了不存、读出来没有；AccountGateway 转给当前账号的库。
  @override
  Future<GatewayResult<SyncRecord>> recordSync(SyncRecord record) async => GatewayResult(ok: true, data: record, source: 'local', fetchedAt: DateTime.now().toUtc().toIso8601String());
  @override
  Future<GatewayResult<List<SyncRecord>>> readSyncRecords() async => GatewayResult(ok: true, data: const [], source: 'local', fetchedAt: DateTime.now().toUtc().toIso8601String());
  Future<GatewayResult<LoginView>> loginRemembered(String account, String password, {required bool remember, String? schoolId}) => login(account, password, schoolId: schoolId);
  Future<GatewayResult<LoginView>> changeAdapter(String schoolId,String password,{required int expectedGeneration}) async =>
      const GatewayResult(ok:false,source:'local',fetchedAt:'',error:GatewayError(code:GatewayCode.adapterUnavailable,message:'此账号的教务适配不可用'));
  Future<bool> isRemembered() async => false;
  bool? peekRemembered() => null;
  // 已登录时用密码核对一次（要验证码时经 submitLoginCaptcha 接着交）后开启记住账号，不切换当前会话。
  Future<GatewayResult<LoginView>> rememberWithPassword(String password) async => const GatewayResult(
    ok: false,
    source: 'local',
    fetchedAt: '',
    error: GatewayError(code: GatewayCode.operationFailed, message: '这里不能开启记住账号'),
  );
  Future<void> forgetCredential() async {}
  Future<void> expireSession() => logout();
  String? takeAccountNotice() => null;
  Future<void> cancelLogin();
  Future<void> logout();
  Future<LegacyImportState> legacyImportState();
  Future<void> deferLegacyImport();
  Future<GatewayResult<LegacyImportReport>> importLegacy();
  Future<void> close();
}

class _NoChanges implements Listenable {
  const _NoChanges();
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

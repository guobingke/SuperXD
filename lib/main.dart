import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'package:superxd/app_background_sync.dart';
import 'package:superxd/app_diagnostics.dart';
import 'package:superxd/app_lifecycle.dart';
import 'package:superxd/app_services.dart';
import 'package:superxd/app_session.dart';
import 'package:superxd/app_shell.dart';
import 'package:superxd/application/app_accounts.dart';
import 'package:superxd/application/app_moments.dart';
import 'package:superxd/application/campus_reminders.dart';
import 'package:superxd/application/campus_timetable.dart';
import 'package:superxd/application/campus_widgets.dart';
import 'package:superxd/application/leisure.dart';
import 'package:superxd/application/network_preference.dart';
import 'package:superxd/application/quick_nav.dart';
import 'package:superxd/device/background_sync.dart';
import 'package:superxd/device/ble_nearby_radio.dart';
import 'package:superxd/device/backup_exclusion.dart';
import 'package:superxd/device/diagnostic_device.dart';
import 'package:superxd/device/app_shortcuts.dart';
import 'package:superxd/device/home_widget_publisher.dart';
import 'package:superxd/device/notification_reminders.dart';
import 'package:superxd/device/relay_font_pack_source.dart';
import 'package:superxd/domain/campus_clock.dart';
import 'package:superxd/domain/campus_log.dart';
import 'package:superxd/domain/network_policy.dart';
import 'package:superxd/local/account_store.dart';
import 'package:superxd/local/developer_settings.dart';
import 'package:superxd/local/diagnostic_log.dart';
import 'package:superxd/local/display_settings.dart';
import 'package:superxd/local/font_packs.dart';
import 'package:superxd/local/network_mode_memory.dart';
import 'package:superxd/local/legal_notice_memory.dart';
import 'package:superxd/local/quick_nav_memory.dart';
import 'package:superxd/page/about_page.dart' show warmPackageInfo;
import 'package:superxd/playground/playground_store.dart';
import 'package:superxd/social/identity_vault.dart';
import 'package:superxd/relay/app_account_vault.dart';
import 'package:superxd/social/nearby_service.dart';
import 'package:superxd/social/social_service.dart';
import 'package:superxd/social/social_spaces.dart';
import 'package:superxd/social/social_store.dart';
import 'package:superxd/theme/campus_glass_probe.dart';
import 'package:superxd/theme/campus_glass_tier.dart';
import 'package:superxd/theme/campus_icons.dart';
import 'package:superxd/theme/campus_loading.dart';
import 'package:superxd/theme/campus_motion.dart';
import 'package:superxd/theme/campus_theme.dart';
import 'package:superxd/theme/glass_panel.dart';
import 'package:superxd/theme/native_glass.dart';
import 'package:superxd/theme/third_party_licenses.dart';

// 启动（组合根）：服务的造法在 app_services.dart，各时机的接线在 app_lifecycle.dart，应用外壳在 app_shell.dart。
// 互不依赖的本机文件与系统调用同时发出、一起等（[人工决策-2026-11-16 17:26:21] 启动并行，用户选定架构推荐方案）；用 Future.wait 等，出错时原样带出那一个的堆栈。
void main() async {
  final launch = Stopwatch()..start();
  // 日志出口注入debugPrint，Android上才进入logcat，见campus_log.dart；正式包先经脱敏再进控制台，避免原始链接或服务端 IP 进 logcat；本机日志打开前先暂存，打开后补记不丢首帧前错误。
  final rawConsole = debugPrint;
  void console(String message) => rawConsole(kReleaseMode ? scrubDiagnosticText(message) : message);
  final earlyLogs = <String>[];
  campusLog = (message) {
    earlyLogs.add(message);
    console(message);
  };
  WidgetsFlutterBinding.ensureInitialized();
  // 致命错误也记进分批更新的健康回报（人工决策见 domain/app_health.dart）：健康记录打开前先放进缓冲，打开后补记、之后直接记。
  // 上次退出原因另走 markExit：那时装的可能是升级前的版本，按出错时刻认版本（11-27 的人工决策见 domain/app_health.dart）。
  final fatalBefore = <DateTime>[], exitsBefore = <DateTime>[];
  void Function(DateTime at) markFatal = fatalBefore.add, markExit = exitsBefore.add;
  // 没被接住的异步错误（火忘式调用漏了 catch）也带堆栈走 campusLog，不只由引擎打到控制台。
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    campusLog('[App] action=uncaught errorType=${error.runtimeType}\n$stack');
    markFatal(DateTime.now());
    return true;
  };
  // 框架报的错（构建、布局、绘制）同样带堆栈走 campusLog、进本机错误记录；调试包照旧在控制台打印原始异常详情，正式包不打原始异常字符串以防泄露地址。
  FlutterError.onError = (details) {
    campusLog('[App] action=flutter_error errorType=${details.exception.runtimeType}\n${details.stack ?? StackTrace.current}');
    markFatal(DateTime.now());
    if (!kReleaseMode) FlutterError.presentError(details);
  };

  // 目录、快捷入口、系统栏与基础服务同时准备，直接进入启动外壳。
  final supportFuture = getApplicationSupportDirectory();
  final temporaryFuture = getTemporaryDirectory();
  final externalFuture = Platform.isAndroid ? getExternalStorageDirectory() : Future<Directory?>.value(null);
  final shortcuts = ChannelAppShortcuts();
  final launchTake = shortcuts.takeLaunch().catchError((Object error, StackTrace stack) {
    campusLog('[Shortcuts] action=take_launch errorType=${error.runtimeType}\n$stack');
    return null;
  });
  // Android 10–14默认不绘制到导航栏后，透明导航栏会露出原生窗口底色（浅色为白条）；15+系统已强制全面屏。
  final edgeToEdge = SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // 两端统一使用竖屏。
  final portrait = SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
  final glassLoad = CampusGlassGuard.load();
  final glassInit = initializeCampusGlass();
  unawaited(warmPackageInfo());
  // 先登记前台、让正在后台自己跑的自动同步停下交还账号库（同一时刻只有一份引擎用账号库，人工决策见 app_background_sync.dart 文件头 11-19 那条）。
  final foregroundClaim = claimAccountStore();
  // Android 上可与阶段 A 并行取库路径与开账号库；iOS 需等 support 目录后先把数据库目录迁到应用支持目录再开库。
  final Future<String>? androidDatabasesPath = Platform.isIOS ? null : getDatabasesPath();
  final Future<AccountStore>? androidStoreOpen = Platform.isIOS ? null : foregroundClaim.then((_) => AccountStore.open(reclaim: true));
  ensureCampusClock();
  configureCampusIcons();
  registerCampusLicenses();

  await Future.wait<Object?>([supportFuture, temporaryFuture, launchTake, edgeToEdge, portrait]);
  final support = await supportFuture, temporary = await temporaryFuture, launched = await launchTake;
  // 直接显示应用；仍让应用外壳在首帧后分批预热，避免集中抢占首帧。
  final splashGone = ValueNotifier(true);
  final releaseGlassHold = holdCampusGlassMeasurement();
  final settled = Completer<void>();
  unawaited(settled.future.whenComplete(releaseGlassHold));
  final firstFrame = WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) => launch.elapsed);
  var attemptCount = 0;

  Future<Widget> runPhaseB() => runBootstrapAttempt((scope) async {
    final attempt = attemptCount++;
    // 并行打开日志、账号库、显示与本机设置。
    // 主要可失败的异步加载都在挂载全局监听（campusLog、watchDeveloperMode、AppHooks、通知订阅）之前完成，
    // 已知初始化失败路径由 BootstrapScope 按依赖逆序清理本轮已获取的资源与监听（共享单实例 SQLite 连接由进程级所有权接管，不盲关），
    // 确保用户点击「重试」时观察者、定时器与后台回调不重复累积；成功后的进程级关闭职责仍归应用生命周期。
    // iOS 上 sqflite 默认把库放在 Documents，那里开放给「文件」App 放导出的文件（会话 Cookie 在账号库里，不能露出去）：库改放应用支持目录的 databases。
    if (Platform.isIOS) await databaseFactory.setDatabasesPath(path.join(support.path, 'databases'));
    final deviceOnly = Platform.isIOS ? Directory(path.join(support.path, 'device_only')) : support;
    final databasesPath = attempt == 0 && androidDatabasesPath != null ? androidDatabasesPath : getDatabasesPath();
    // AccountStore(reclaim: true) 为进程级单实例 SQLite 连接（人工决策见 local/account_store.dart），失败重试时不关闭共享连接，由下次 open 接管复用。
    final storeOpen = attempt == 0 && androidStoreOpen != null
        ? androidStoreOpen
        : foregroundClaim.then((_) => AccountStore.open(reclaim: true));
    // 诊断包上传走同一个自建中转（人工决策见 domain/diagnostic_upload.dart）；没配中转时为空，开发者选项里不出现上传。
    // 登录着应用账号时传完紧接着认领到账号下（application/account_diagnostics.dart 包一层）；应用账号在后面才建好，认领只在用户点了上传以后才读它。
    late final AppAccounts? appAccounts;
    // 联网偏好（人工决策见 domain/network_policy.dart 的 11-16 22:24:59 那条）在下面并行打开；诊断包认领只在用户点了上传以后才读它。
    late final NetworkPreference network;
    bool networkOnline() => network.online;
    // 自建中转：地址与签名请求的传输只建一份，下面各个造法共用（没配中转时为空，见 app_services.dart 的 RelayWiring）；
    // 签名请求的出口策略按联网偏好拒掉仅本机时不许的服务，发请求时才问它（那时联网偏好早已打开）。
    final relay = relayWiring(allows: (service) => network.allows(service));
    final diagnostics = diagnosticsOf(relay, () => appAccounts, online: networkOnline);
    final logsOpen = scope.track(
      externalFuture.then((external) => DiagnosticLog.open(
        directory: Directory(path.join((external ?? deviceOnly).path, 'logs')),
        exports: Directory(path.join(temporary.path, 'diagnostics_export')),
        publish: publishDiagnosticArchive,
        uploader: diagnostics,
      )),
      (logs) => logs.flush(settle: true),
    );
    final developerOpen = scope.track(
      DeveloperSettings.open(File(path.join(deviceOnly.path, 'developer.json'))),
      (developer) => developer.dispose(),
    );
    final legalOpen = LegalNoticeMemory.open(File(path.join(support.path, 'legal_notice.json')));
    final schools = genchSchools();
    scope.register(schools.dispose);
    // 衬线等要下载的字体（人工决策见 domain/font_pack.dart）：文件在应用支持目录的 font_packs（排除备份）；选着的在显示设置打开时核对并注册，
    // 升级上来还没下的等同意协议与政策之后自动下回来（见下面 ensureFontPack）；没配中转时下不了。
    final fontPacks = FontPackLibrary(directory: Directory(path.join(support.path, 'font_packs')), source: switch (relay) {
      final relay? => RelayFontPackSource(relay.base),
      null => null,
    });
    // DisplaySettings.dispose() 只撤销自身 Notifier 与字体包监听，不盲关进程级单实例 display_settings.db 连接，重试时可无缝接管。
    final displayOpen = scope.track(
      DisplaySettings.open(wallpaperDirectory: Directory(path.join(support.path, 'display', 'wallpaper')), fontPacks: fontPacks),
      (display) => display.dispose(),
    );
    final networkOpen = FileNetworkModeMemory.open(File(path.join(support.path, 'network_mode.json')), legacy: File(path.join(support.path, 'leisure.json')));
    // 今天页侧栏的常用与最近（人工决策见 page/side_drawer.dart）：设备级，只存本机。
    final quickOpen = FileQuickNavMemory.open(File(path.join(support.path, 'quick_nav.json')));
    final healthOpen = scope.track(appHealthOf(support, relay), (health) => health.dispose());
    final notesOpen = scope.track(developerNotes(support, relay), (notes) => notes?.dispose());

    await Future.wait<Object?>([logsOpen, developerOpen, storeOpen, displayOpen, glassLoad, glassInit, databasesPath, networkOpen, legalOpen, quickOpen, healthOpen, notesOpen]);
    final logs = await logsOpen;
    final developer = await developerOpen, store = await storeOpen, display = await displayOpen;
    final socialDirectory = await databasesPath, legal = await legalOpen;
    final health = await healthOpen, notes = await notesOpen;
    network = NetworkPreference(memory: await networkOpen);
    scope.register(network.dispose);
    final quickNav = QuickNav(memory: await quickOpen);
    scope.register(quickNav.dispose);

    final session = AppSession(GenchAccountGateway(store: store, schools: schools));
    scope.register(session.dispose);
    final reminders = CampusReminders(gateway: session.gateway, port: NotificationReminders());
    final widgetPort = HomeWidgetPublisher();
    final widgets = CampusWidgets(gateway: session.gateway, port: widgetPort);
    // 私信（人工决策见 social/social_service.dart）：每个应用账号一份，库在数据库目录（旧版的 social.db 与 social 文件夹，见 social/social_spaces.dart）；
    // 挂账号用应用账号的设备密钥签名，中转说账号不在了让应用账号马上核一次。
    final social = SocialService(
      spaces: SocialSpaces(vault: SecureIdentityVault(), directory: socialDirectory),
      accountKeys: relay?.accountKeys ?? SecureAppAccountVault(),
      transport: relay?.transportFor(NetworkService.social),
      accountGone: () => unawaited(appAccounts?.check(force: true)),
      polling: true,
      interactionBusy: campusInteractionActive,
    );
    scope.register(social.dispose);
    // 面对面私信（蓝牙，人工决策见 social/nearby_service.dart）：设备级，身份在私信的安全存储命名空间（nearby 一项），库是 social 文件夹里的 nearby.db（同私信排除备份）；
    // 蓝牙插件只在面对面页打开时才创建，这里只造服务、不碰蓝牙。
    final nearby = NearbyService(radio: BleNearbyRadio(), vault: SecureIdentityVault(), openStore: () async {
      final folder = Directory(path.join(socialDirectory, SocialSpaces.accountFolder));
      await folder.create(recursive: true);
      return SocialStore.open(path.join(folder.path, 'nearby.db'));
    });
    scope.register(nearby.dispose);
    appAccounts = appAccountsOf(relay, onDeleted: (account) {
      unawaited(social.forgetAccount(account));
      unawaited(nearby.forgetAccount(account.accountId));
    });
    if (appAccounts case final accounts?) scope.register(accounts.dispose);
    // 仅本机时（联网偏好）解锁只认公开与下架、不联网，灰度与节日抽签不按等级加权、不问点名（11-16 起取代娱乐与积分的开关，见 domain/leisure.dart）。
    final challenges = challengesOf(relay, appAccounts);
    // 第二批：灰度配置、应用内更新、节日、前台账号库占用与本机账号会话并发打开。
    final rolloutsOpen = scope.track(
      rolloutsOf(support, relay, appAccounts, challenges, online: networkOnline),
      (rollouts) => rollouts.dispose(),
    );
    final updatesOpen = scope.track(
      rolloutsOpen.then((rollouts) => appUpdates(support, relay, rollouts)),
      (updates) => updates?.dispose(),
    );
    final festivalsOpen = scope.track(
      festivalsOf(support, relay, appAccounts, online: networkOnline),
      (festivals) => festivals.dispose(),
    );
    final sessionRestore = session.restore().catchError((Object error, StackTrace stack) {
      campusLog('[AppSession] action=restore errorType=${error.runtimeType}\n$stack');
    });
    await Future.wait<Object?>([rolloutsOpen, updatesOpen, festivalsOpen, sessionRestore, foregroundClaim]);
    final rollouts = await rolloutsOpen, updates = await updatesOpen, festivals = await festivalsOpen;

    // 提交阶段（零 await）：全部本机存储与服务已就绪，一次性接通全局日志、开发者监听、生命周期钩子与后台对账。
    final previousLog = campusLog;
    scope.register(() => campusLog = previousLog);
    campusLog = logs.tee(rawConsole, scrubConsole: kReleaseMode);
    for (final line in earlyLogs) {
      logs.record(line);
    }
    final stopDeveloperWatch = watchDeveloperMode(developer, logs, environment: appEnvironment);
    scope.register(stopDeveloperWatch);
    // 选壁纸走系统照片选择器：不申请存储权限，只拿到用户选中的那一张（API 36 起插件默认如此，更低版本须显式打开）。
    final picker = ImagePickerPlatform.instance;
    if (picker is ImagePickerAndroid) picker.useAndroidPhotoPicker = true;
    // 玻璃显示自检只在安卓上截图（iOS 是系统组件与固定磨砂档），人工决策见 theme/campus_glass_tier.dart 的 11-16 那条。
    if (!campusIos) campusGlassProbe = CampusGlassGuard.probe;
    final unlocks = unlocksOf(relay, rollouts, appAccounts, accountOn: networkOnline);
    final playground = PlaygroundStore.inSupportDirectory();
    // 删除数据清本机的游乐场记录与记着的等级（服务器上的由 Leisure 经挑战与积分先删，仅本机时只删本机）；联网偏好变了、删了数据，解锁都重新判定。
    final leisure = Leisure(deleteRemote: challenges?.deleteData, signedIn: () => network.online && (challenges?.signedIn ?? false), clearLocal: () async {
      await playground.clear();
      await rollouts.forgetLevel();
    });
    scope.register(leisure.dispose);
    if (unlocks != null) {
      leisure.addListener(unlocks.reconsider);
      network.addListener(unlocks.reconsider);
      scope.register(() {
        leisure.removeListener(unlocks.reconsider);
        network.removeListener(unlocks.reconsider);
      });
    }
    // 打扰时机（人工决策见 application/app_moments.dart）：上下课的安静期按当前账号本机今天的课算，只读本地。
    final moments = AppMoments(notes: notes, festivals: festivals, updates: updates, timetable: () => campusTimetableToday(session.gateway, signedIn: session.loggedIn));
    scope.register(moments.dispose);
    final services = AppServices(display: display, reminders: reminders, social: social, nearby: nearby, updates: updates, legal: legal, developer: developer, logs: logs, shortcuts: shortcuts, shortcutsCache: Directory(path.join(temporary.path, 'shortcuts')), notes: notes, festivals: festivals, appAccounts: appAccounts, diagnostics: diagnostics, challenges: challenges, unlocks: unlocks, playground: playground, leisure: leisure, moments: moments, health: health, network: network, features: rollouts, quickNav: quickNav, schools: schools);
    final app = SuperXdApp(session: session, services: services, launch: launched, splashGone: splashGone);
    // 各功能在同意协议与政策之后、回到前台时做什么，统一挂在生命周期钩子上（见 app_lifecycle.dart）。
    final hooks = AppHooks(agreed: legal.agreed, policy: network, settled: settled.future);
    scope.register(hooks.dispose);
    // 私信跟着当前应用账号；打开失败只影响私信（状态 failed），不影响应用。已开启私信的会立即联网收取，所以等用户同意协议与政策之后再打开。
    watchSocial(social, appAccounts, hooks, network: network);
    watchNearby(nearby, appAccounts);
    // 选着字体包而本机没有（升级上来原先就选着衬线的）：同意之后下回来，装好界面就换过去；失败下次启动再试。
    hooks.afterAgreed('FontPacks', display.ensureFontPack, service: NetworkService.fontPack);
    watchLocalSchedule(session, hooks, reminders: reminders, widgets: widgets);
    watchWidgetTheme(display, widgetPort);
    if (updates != null) watchAppUpdates(updates, hooks);
    watchMoments(moments, hooks, notes: notes, festivals: festivals, appAccounts: appAccounts);
    // 建桥教务需要用户在场，不安排自动同步；仅撤销多校版可能遗留的系统任务，不改账号设置。
    hooks.afterSettled('CancelLegacyAutoSync', WorkmanagerSyncScheduler(autoSyncDispatcher).cancel);
    if (appAccounts != null) watchAppAccounts(appAccounts, hooks);
    watchRollouts(rollouts, hooks);
    watchAppHealth(health, hooks);
    if (unlocks != null) watchUnlocks(unlocks, hooks);
    hooks.afterSettled('PlaygroundWarm', () => playground.ready.then<void>((_) {}));

    scope.commit();
    earlyLogs.clear();
    for (final at in fatalBefore) {
      unawaited(health.markFatal(at));
    }
    for (final at in exitsBefore) {
      unawaited(health.markExit(at));
    }
    markFatal = (at) => unawaited(health.markFatal(at));
    markExit = (at) => unawaited(health.markExit(at));
    unawaited(recordExitReasons(marker: File(path.join(support.path, 'last_exit_seen')), read: readExitReasons, onAbnormal: (at) => markExit(at)));
    // iOS 默认把应用数据带进 iCloud 备份与换机迁移：与安卓 data_extraction_rules.xml 排除的同一批（百宝箱、下载记录、字体包、教务插件、日志与开发者设置、私信库）在这里标记排除；钥匙串见 ios/Runner/DeviceOnlyData.swift。
    // [人工决策-2026-12-04 19:57:41] 整个 edu_plugins 目录排除出备份与换机迁移，会话快照留在账号库。
    if (Platform.isIOS) {
      unawaited(excludeFromBackup(
        folders: [
          for (final folder in ['toolbox', 'backgroundDownloaderTaskRecords', 'backgroundDownloaderResumeData', 'backgroundDownloaderDatabase', 'font_packs', 'edu_plugins']) Directory(path.join(support.path, folder)),
          deviceOnly,
          Directory(path.join(socialDirectory, SocialSpaces.accountFolder)),
        ],
        files: [
          File(path.join(socialDirectory, SocialSpaces.legacyDatabase)),
          File(path.join(socialDirectory, '${SocialSpaces.legacyDatabase}-wal')),
          File(path.join(socialDirectory, '${SocialSpaces.legacyDatabase}-shm')),
        ],
      ));
    }
    // 首帧上屏：健康回报的启动档按这段时长记（只记档位次数，人工决策见 domain/app_health.dart 的 11-17 那条）。
    unawaited(firstFrame.then((elapsed) {
      if (campusDiagnostics) campusLog('[App] action=first_frame ms=${elapsed.inMilliseconds}');
      return health.markLaunch(elapsed);
    }));
    // 低电量（iOS）与省电模式（安卓）时装饰动效停下，先要一次当前状态（见 theme/native_glass.dart 的 nativeLowPower）。
    unawaited(watchNativeLowPower());
    unawaited(checkLegalNotice(legal));
    return app;
  });

  runApp(DirectBootstrap(loadApp: runPhaseB, onSettled: settled.complete));
}

enum BootstrapPhase { initializing, ready, failed }

// 启动尝试的资源清理作用域（覆盖已知初始化失败与重试路径）：跟踪本轮已获取的服务与监听；
// 若提交前失败，按依赖逆序清理已就绪项并接住并发批中晚于失败才解析的 Future，避免重试时累积重复监听、定时器或服务实例。
class BootstrapScope {
  final _cleanups = <Future<void> Function()>[];
  bool _committed = false;
  bool _rolledBack = false;

  void register(FutureOr<void> Function() cleanup) {
    if (_committed) return;
    if (_rolledBack) {
      unawaited(Future.sync(cleanup).catchError(_logCleanupError));
      return;
    }
    _cleanups.add(() => Future.sync(cleanup));
  }

  Future<T> track<T>(Future<T> future, FutureOr<void> Function(T value) release) {
    return future.then((value) {
      if (_rolledBack) {
        unawaited(Future.sync(() => release(value)).catchError(_logCleanupError));
      } else if (!_committed) {
        _cleanups.add(() => Future.sync(() => release(value)));
      }
      return value;
    });
  }

  void commit() {
    _committed = true;
    _cleanups.clear();
  }

  Future<void> rollback() async {
    if (_committed || _rolledBack) return;
    _rolledBack = true;
    final tasks = _cleanups.reversed.toList(growable: false);
    _cleanups.clear();
    for (final cleanup in tasks) {
      try {
        await cleanup();
      } catch (error, stack) {
        _logCleanupError(error, stack);
      }
    }
  }

  static void _logCleanupError(Object error, StackTrace stack) {
    campusLog('[App] action=bootstrap_cleanup errorType=${error.runtimeType}\n$stack');
  }
}

Future<T> runBootstrapAttempt<T>(Future<T> Function(BootstrapScope scope) body) async {
  final scope = BootstrapScope();
  try {
    return await body(scope);
  } catch (_) {
    await scope.rollback();
    rethrow;
  }
}

// 冷启动与快捷入口使用同一外壳。启动失败时可原地重试，不额外等待动画。
class DirectBootstrap extends StatefulWidget {
  const DirectBootstrap({super.key, required this.loadApp, this.onSettled});
  final Future<Widget> Function() loadApp;
  final VoidCallback? onSettled;

  @override
  State<DirectBootstrap> createState() => _DirectBootstrapState();
}

class _DirectBootstrapState extends State<DirectBootstrap> {
  BootstrapPhase _phase = BootstrapPhase.initializing;
  Widget? _app;
  int _attempt = 0;
  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final attempt = ++_attempt;
    widget.loadApp().then((app) {
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _app = app;
        _phase = BootstrapPhase.ready;
      });
      // 加载页和失败恢复页不计入首屏交互保护期。等主应用真正完成首帧后再开始计时。
      if (widget.onSettled case final onSettled?) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || attempt != _attempt) return;
          _settleTimer = Timer(const Duration(milliseconds: 600), onSettled);
        });
      }
    }, onError: (Object error, StackTrace stack) {
      if (!mounted || attempt != _attempt) return;
      campusLog('[App] action=bootstrap errorType=${error.runtimeType}\n$stack');
      setState(() => _phase = BootstrapPhase.failed);
    });
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_phase) {
    BootstrapPhase.ready when _app != null => _app!,
    BootstrapPhase.failed => _BootstrapRecoveryApp(onRetry: () {
      setState(() => _phase = BootstrapPhase.initializing);
      _load();
    }),
    _ => const _BootstrapLoadingApp(),
  };
}

class _BootstrapLoadingApp extends StatelessWidget {
  const _BootstrapLoadingApp();

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: campusTheme(),
    home: const Scaffold(body: Center(child: CampusLoading(label: '正在准备'))),
  );
}

class _BootstrapRecoveryApp extends StatelessWidget {
  const _BootstrapRecoveryApp({this.onRetry});
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: campusTheme(),
    home: Scaffold(
      body: SafeArea(
        child: CampusLoadError(
          message: '启动遇到问题，请重试',
          onRetry: onRetry ?? () {},
        ),
      ),
    ),
  );
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:superxd/app_services.dart';
import 'package:superxd/domain/account.dart';
import 'package:superxd/domain/school_profile.dart';
import 'package:superxd/edu/builtin_schools.dart';
import 'package:superxd/edu/edu_adapters.dart';
import 'package:superxd/local/account_store.dart';
import 'package:superxd/local/app_database.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('生产注册表只有建桥，不加载插件或接受自填地址', () async {
    final schools = genchSchools();
    addTearDown(schools.dispose);
    expect(schools.loaded, isTrue);
    expect(schools.profiles, [builtinGenchSchool]);
    expect(schools.loginSchool.profile, builtinGenchSchool);
    expect(schools.plugins, isNull);
    expect(schools.addableSystems, isEmpty);
    expect(schools.systems.single.adapterId, genchAdapterId);
    final result = await schools.addCustom(
      'builtin.kingo',
      '其他学院',
      'https://example.edu',
    );
    expect(result.entry, isNull);
    expect(schools.profiles, [builtinGenchSchool]);
    expect(await schools.rememberLoginSchool(builtinKingoSchool.id), isNotNull);
  });

  test('前后台均略过旧校账号且保留数据，建桥本机账号仍能恢复', () async {
    final temp = await Directory.systemTemp.createTemp('gench-single-');
    addTearDown(() => temp.delete(recursive: true));
    final schools = genchSchools();
    addTearDown(schools.dispose);
    Future<GenchAccountGateway> open() async {
      final store = await AccountStore.open(directory: temp.path);
      return GenchAccountGateway(store: store, schools: schools);
    }

    final gateway = await open();
    final store = gateway.store;
    const old = AccountIdentity(source: builtinKingoOrigin, loginId: 'example');
    final oldDb = await store.openAccount(old);
    await oldDb.writeSession(
      const SavedSession(
        loginId: 'example',
        displayName: '',
        className: '',
        cookieJson: '{}',
        savedAt: 'stamp',
      ),
    );
    await oldDb.close();
    await store.activate(old);
    expect((await gateway.restoreSession()).ok, isFalse);
    expect((await gateway.restoreLocalSession()).ok, isFalse);
    expect(gateway.activeIdentity, isNull);
    expect((await store.currentIdentity())?.source, old.source);
    expect(gateway.adapters!.create(), isA<GenchLocalAdapter>());
    expect((await gateway.openGench()).ok, isTrue);
    expect((await gateway.legacyImportState()).available, isFalse);
    await gateway.close();
    final restored = await open();
    addTearDown(restored.close);
    final active = (await restored.store.currentIdentity())!;
    final binding = await restored.store.bindingOf(active);
    await restored.store.saveBinding(
      active,
      const AccountAdapterBinding(
        schoolId: 'other',
        adapterId: genchAdapterId,
        adapterVersion: '1',
      ),
    );
    expect((await restored.restoreSession()).ok, isFalse);
    expect((await restored.store.bindingOf(active))?.schoolId, 'other');
    await restored.store.saveBinding(active, binding);
    expect((await restored.restoreSession()).ok, isTrue);
    expect(restored.activeSchool?.id, builtinGenchSchool.id);
    final saved = await restored.store.openAccount(old);
    expect((await saved.readSession())?.loginId, old.loginId);
    await saved.close();
  });
}

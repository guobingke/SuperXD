import 'package:flutter/material.dart';

import 'package:superxd/domain/campus_gateway.dart';
import 'package:superxd/domain/gench_grades.dart';
import 'package:superxd/domain/gench_schedule.dart';
import 'package:superxd/domain/gateway_code.dart';
import 'package:superxd/domain/schedule_edit.dart';
import 'package:superxd/domain/schedule_store.dart';
import 'package:superxd/gateway/account_access.dart';
import 'package:superxd/page/gench_webview.dart';
import 'package:superxd/theme/campus_icons.dart';
import 'package:superxd/theme/campus_tokens.dart';
import 'package:superxd/theme/dot_separated_text.dart';
import 'package:superxd/theme/scroll_edge_fade.dart';
import 'package:superxd/theme/campus_surface.dart';
import 'package:superxd/theme/campus_transitions.dart';

AccountAccess? genchAccount(CampusGateway gateway) =>
    gateway is AccountAccess && gateway.isGenchLocal ? gateway : null;

Future<bool> syncGenchGrades(
  BuildContext context,
  AccountAccess account,
) async {
  final generation = account.generation;
  final owner = account.activeSession?.loginId;
  if (owner == null || owner == '建桥本机课表') {
    await showCampusNotice(context, '请先在「今天」同步课表与成绩，建立按学号保存的个人课表。');
    return false;
  }
  final data = await Navigator.of(context, rootNavigator: true)
      .push<GenchTransfer>(
        CampusPageRoute(
          name: 'GenchGrades',
          builder: (_) => GenchWebView(grades: true, expectedStudentId: owner),
        ),
      );
  if (!context.mounted || data == null || generation != account.generation) {
    return false;
  }
  try {
    if (data.studentId != owner || data.grades == null) {
      await showCampusNotice(context, '未能核对工作台账号，未保存成绩。');
      return false;
    }
    final views = parseGenchGrades(data.grades!);
    final previous = await account.listGenchGradeTerms();
    if (!context.mounted || generation != account.generation) return false;
    if (!previous.ok) {
      await showCampusNotice(context, '无法核对原成绩，请重试');
      return false;
    }
    final incoming = views.map((view) => view.term.key).toSet();
    if (previous.data!.any((term) => !incoming.contains(term.key))) {
      final replace = await showCampusConfirm(
        context,
        title: '本次读取的学期减少了',
        message: '可能是成绩单还未加载完成。是否仅保留这次读取到的成绩？',
        action: '替换',
        destructive: true,
      );
      if (!replace || !context.mounted || generation != account.generation) {
        return false;
      }
    }
    final result = await account.importGenchGrades(
      views,
      studentId: owner,
      expectedGeneration: generation,
    );
    if (!context.mounted || generation != account.generation) return false;
    if (!result.ok) {
      await showCampusNotice(context, result.error?.message ?? '成绩同步失败，请重试');
      return false;
    }
    showCampusToast(context, '已同步 ${views.length} 个学期，共 ${result.data} 条成绩');
    return true;
  } on FormatException catch (e) {
    if (context.mounted) await showCampusNotice(context, e.message);
    return false;
  }
}

typedef _SyncData = ({
  String owner,
  GenchSchedule pack,
  List<GradesView>? grades,
});

Future<_SyncData?> _readWeb(BuildContext context, {String? owner}) async {
  final data = await Navigator.of(context, rootNavigator: true)
      .push<GenchTransfer>(
        CampusPageRoute(
          name: 'GenchWebView',
          builder: (_) => GenchWebView(expectedStudentId: owner),
        ),
      );
  if (!context.mounted || data == null) return null;
  try {
    if (data.schedule == null || (owner != null && data.studentId != owner)) {
      await showCampusNotice(context, '未能核对工作台账号，未保存数据。');
      return null;
    }
    final pack = GenchSchedule.parse(data.schedule!);
    List<GradesView>? grades;
    try {
      if (data.grades != null) grades = parseGenchGrades(data.grades!);
    } on FormatException {
      final proceed = await showCampusConfirm(
        context,
        title: '未能识别完整成绩单',
        message: '已读到课表。可以先保存课表，保留本机已有成绩，稍后在成绩页重试。',
        action: '仅保存课表',
      );
      if (!context.mounted || !proceed) return null;
    }
    if (pack.warnings.isNotEmpty &&
        !await showCampusConfirm(
          context,
          title: '有时段需要核对',
          message: pack.warnings.join('\n'),
          action: '继续同步',
        )) {
      return null;
    }
    return (owner: data.studentId, pack: pack, grades: grades);
  } on FormatException catch (error) {
    if (context.mounted) {
      await showCampusNotice(context, '课表未保存：${error.message}');
    }
    return null;
  }
}

Future<bool> _replace(
  BuildContext context,
  GenchSchedule pack,
) => showCampusConfirm(
  context,
  title: '替换本学期课表？',
  message:
      '${pack.term.label}有不同的本机课表。将使用教务的 ${courseGroups(pack.courses).length} 门课，旧课表可在历史版本恢复。',
  action: '替换',
  destructive: true,
);

// 取消、返回与解析失败都不切换账号。第一次写入和相同数据不需要二次确认。
Future<GatewayResult<LoginView>?> loginGench(
  BuildContext context,
  AccountAccess gateway,
) async {
  final generation = gateway.generation;
  final data = await _readWeb(context);
  if (!context.mounted || data == null || generation != gateway.generation) {
    return null;
  }
  final pack = data.pack;
  Future<GatewayResult<LoginView>> save(String? revision) => gateway.openGench(
    pack: pack,
    studentId: data.owner,
    gradeViews: data.grades,
    expectedGeneration: generation,
    expectedRevisionId: revision,
  );
  final result = await save(null);
  final error = result.error;
  if (error?.code != GatewayCode.revisionConflict || error?.detail == null) {
    return result;
  }
  if (!context.mounted ||
      generation != gateway.generation ||
      !await _replace(context, pack)) {
    return null;
  }
  if (!context.mounted || generation != gateway.generation) return null;
  return save(error!.detail);
}

Future<bool> syncGench(BuildContext context, AccountAccess gateway) async {
  final generation = gateway.generation;
  final owner = gateway.activeSession?.loginId;
  if (owner == null) return false;
  if (owner == '建桥本机课表') {
    // 旧课表没有经过身份核对，保留原库，只在校方同步成功后切换。
    final result = await loginGench(context, gateway);
    if (context.mounted && result != null && !result.ok) {
      await showCampusNotice(context, result.error?.message ?? '同步失败，请重试');
    }
    return result?.ok == true && generation == gateway.generation;
  }
  final data = await _readWeb(context, owner: owner);
  if (!context.mounted || data == null || generation != gateway.generation) {
    return false;
  }
  final pack = data.pack;
  final current = await gateway.readSchedule(ScheduleScope.term(pack.term));
  if (!context.mounted || generation != gateway.generation) return false;
  final before = current.data;
  if (!current.ok || before == null) {
    await showCampusNotice(context, '无法读取本机课表，请重试');
    return false;
  }
  final changed =
      before.revisionId != null &&
      (before.termStartDate != pack.start ||
          fingerprint(before.courses) != fingerprint(pack.courses));
  if (changed && !await _replace(context, pack)) return false;
  if (!context.mounted || generation != gateway.generation) return false;
  final saved = await gateway.importGench(
    pack,
    expectedGeneration: generation,
    expectedRevisionId: before.revisionId,
    studentId: owner,
    gradeViews: data.grades,
  );
  if (context.mounted && generation == gateway.generation) {
    if (saved.ok) {
      final note = data.grades == null
          ? '，未更新成绩'
          : '和 ${data.grades!.length} 个学期的成绩';
      showCampusToast(
        context,
        '已同步 ${courseGroups(pack.courses).length} 门课$note',
      );
    } else {
      await showCampusNotice(context, saved.error?.message ?? '课表保存失败，请重试');
    }
  }
  return saved.ok;
}

Future<bool> showGenchImport(
  BuildContext context,
  AccountAccess account,
) async {
  final done = await Navigator.of(context, rootNavigator: true).push<bool>(
    CampusPageRoute(
      name: 'GenchImportPage',
      builder: (_) => GenchImportPage(gateway: account),
    ),
  );
  if (done == true && context.mounted) showCampusToast(context, '已导入建桥课表');
  return done == true;
}

class GenchImportPage extends StatefulWidget {
  const GenchImportPage({super.key, required this.gateway});
  final AccountAccess gateway;

  @override
  State<GenchImportPage> createState() => _GenchImportPageState();
}

class _GenchImportPageState extends State<GenchImportPage> {
  final _input = TextEditingController();
  late final int _generation;
  GenchSchedule? _preview;
  String? _error;
  String? _revision;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _generation = widget.gateway.generation;
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _web() async {
    if (await syncGench(context, widget.gateway) && mounted) {
      Navigator.pop(context, true);
    }
  }

  Future<void> _parse(String input) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final pack = GenchSchedule.parse(input);
      final view = await widget.gateway.readSchedule(
        ScheduleScope.term(pack.term),
      );
      if (!mounted) return;
      if (!view.ok ||
          view.data == null ||
          widget.gateway.generation != _generation) {
        setState(() => _error = '无法读取本机课表，请返回重试');
        return;
      }
      setState(() {
        _preview = pack;
        _revision = view.data!.revisionId;
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '未能预览，请检查课表内容');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(GenchSchedule pack) async {
    setState(() => _busy = true);
    try {
      final saved = await widget.gateway.importGench(
        pack,
        expectedRevisionId: _revision,
        expectedGeneration: _generation,
      );
      if (!mounted) return;
      if (saved.ok) {
        Navigator.pop(context, true);
      } else {
        await showCampusNotice(context, saved.error?.message ?? '未能保存，请重新预览');
      }
    } catch (_) {
      if (mounted) await showCampusNotice(context, '保存失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pack = _preview;
    final title = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回',
          onPressed: _busy ? null : () => Navigator.pop(context),
          icon: const CampusIcon(CampusIcons.back),
        ),
        title: Text(pack == null ? '导入建桥课表' : '核对课表'),
      ),
      body: CampusScrollFade(
        child: SafeArea(
          bottom: false,
          child: ListView(
            key: ValueKey(pack != null),
            padding: campusScrollPadding(context, const EdgeInsets.all(16)),
            children: [
              if (pack == null) ...[
                CampusSurface(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('从建桥工作台同步', style: title),
                      const SizedBox(height: CampusGap.small),
                      const Text('自动同步全部周次、实验课和成绩，按学号保存在本机。已有个人课表变动时，确认后才替换。'),
                      const SizedBox(height: CampusGap.small),
                      const Text('校方网页可能保留登录状态，请勿在共用设备上登录。'),
                      const SizedBox(height: CampusGap.medium),
                      FilledButton(
                        onPressed: _busy ? null : _web,
                        child: const Text('登录建桥工作台并同步'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: CampusGap.large),
                if (widget.gateway.activeSession?.loginId != '建桥本机课表')
                  const Text('电脑导入的课表不含学号。请在切换账号时选择「进入本机课表」，再从学业页导入。')
                else
                  CampusSurface(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('从电脑导入', style: title),
                        const SizedBox(height: CampusGap.small),
                        const Text('把课表和星期表头复制到 gench_import.html，再粘贴生成的文本。'),
                        const SizedBox(height: CampusGap.medium),
                        TextField(
                          controller: _input,
                          minLines: 2,
                          maxLines: 4,
                          enabled: !_busy,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(labelText: '导入文本'),
                        ),
                        const SizedBox(height: CampusGap.medium),
                        OutlinedButton(
                          onPressed: _busy ? null : () => _parse(_input.text),
                          child: const Text('预览课表'),
                        ),
                      ],
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ] else ...[
                Text(pack.term.label, style: title),
                DotSeparatedText(
                  '开学日 ${pack.start} · ${courseGroups(pack.courses).length} 门课 · ${pack.courses.fold<int>(0, (sum, c) => sum + c.meetings.length)} 个时段',
                ),
                const SizedBox(height: CampusGap.small),
                for (final warning in pack.warnings)
                  Text(
                    warning,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                Text(
                  '将设为当前学期，并使用建桥 14 节作息。${_revision == null ? '' : '本学期原课表将被替换，可在历史版本恢复。'}',
                ),
                for (final course in pack.courses)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: DotSeparatedText(
                      [
                        course.courseName,
                        course.teacherName,
                      ].where((s) => s.isNotEmpty).join(' · '),
                    ),
                    subtitle: Text(
                      course.meetings.map(meetingLabel).join('\n'),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: pack == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _preview = null),
                      child: const Text('返回修改'),
                    ),
                    const SizedBox(width: CampusGap.medium),
                    Expanded(
                      child: FilledButton(
                        onPressed: _busy ? null : () => _save(pack),
                        child: Text(_revision == null ? '确认导入' : '确认替换'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

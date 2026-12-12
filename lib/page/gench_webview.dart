import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:superxd/page/gench_progress.dart';
import 'package:superxd/theme/campus_icons.dart';
import 'package:superxd/theme/campus_tokens.dart';
import 'package:superxd/theme/campus_transitions.dart';

const genchCourseTable =
    'https://eams.gench.edu.cn/student/for-std/course-table';
const genchGradeSheet = 'https://eams.gench.edu.cn/student/for-std/grade/sheet';
const _sheetPath = r'^/student/for-std/grade/sheet/semester-index/[0-9]+/?$';
const genchPortal = 'https://my.gench.edu.cn/';
const _signIn = '${genchPortal}FAP5.IdentityServer/SignIn2.html';
const _desktop = '${genchPortal}FAP5.Portal/pc2.html';
const _manualHelp = '请从左上角展开菜单，打开「教学培养 → 教务系统」，看到教务首页后点下方读取课表。';
const _mobileHelp = '请点「电脑版工作台」。若仍跳回手机版，可返回使用电脑导入。';

bool isGenchPage(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.userInfo.isEmpty &&
      (uri.host == 'gench.edu.cn' || uri.host.endsWith('.gench.edu.cn'));
}

String decodeGenchResult(Object value) {
  final raw = value.toString();
  if (raw.length <= 524288) {
    final result = raw.startsWith('"') ? jsonDecode(raw) : raw;
    if (result is String && result.startsWith('{')) return result;
  }
  throw const FormatException('请确认已选择全部周次并勾选含实验。');
}

bool isGenchTimetable(String url) {
  final uri = Uri.tryParse(url);
  return isGenchPage(url) &&
      uri!.origin == 'https://eams.gench.edu.cn' &&
      uri.path == '/student/for-std/course-table';
}

// 只从教务「我的成绩」公共入口进入，落地地址由学校决定，不构造学生路径。
bool isGenchGradeSheet(String url) {
  final uri = Uri.tryParse(url);
  return isGenchPage(url) &&
      uri!.origin == 'https://eams.gench.edu.cn' &&
      RegExp(_sheetPath).hasMatch(uri.path);
}

// 页面通过异步请求填表，连续两次拿到同一份完整课表才交回。每次主页面导航重新计数。
class GenchTableReader {
  String? _candidate;
  String? accept(Object value) {
    try {
      final next = decodeGenchResult(value);
      if (_candidate == next) return next;
      _candidate = next;
    } on FormatException {
      _candidate = null;
    }
    return null;
  }
}

class GenchTransfer {
  const GenchTransfer({required this.studentId, this.schedule, this.grades});
  final String studentId;
  final String? schedule;
  final String? grades;
}

enum _Stage { schedule, grades, verify }

Future<String> _tableReader({
  required bool grades,
  required bool idOnly,
}) async {
  if (grades) {
    final source = await rootBundle.loadString('tool/gench_grades.js');
    return '''
(() => {
  if (location.origin !== 'https://eams.gench.edu.cn' ||
      !new RegExp('$_sheetPath').test(location.pathname)) return '';
  $source
  return readGenchGrades(document);
})()
''';
  }
  final html = await rootBundle.loadString('tool/gench_import.html');
  final extractor = html
      .split('// BEGIN GENCH TABLE')
      .last
      .split('// END GENCH TABLE')
      .first;
  return '''
(() => {
  if (location.origin + location.pathname !== '$genchCourseTable') return '';
  $extractor
  const studentId = readGenchStudentId(document.body);
  if (!studentId) return '';
  if ($idOnly) return JSON.stringify({studentId});
  const table = readGenchTimetable(document.body);
  return table ? JSON.stringify({studentId,table}) : '';
})()
''';
}

class GenchWebView extends StatefulWidget {
  const GenchWebView({super.key, this.grades = false, this.expectedStudentId});
  final String? expectedStudentId;
  final bool grades;
  @override
  State<GenchWebView> createState() => _GenchWebViewState();
}

class _GenchWebViewState extends State<GenchWebView> {
  _Stage _stage = _Stage.schedule;
  // 本轮一旦核对过学号，重登也不能中途换号。退出同步页才解除绑定。
  String? _studentId;
  bool _reauthTried = false;
  bool _signingIn = false;
  String? _schedule;
  String? _grades;
  bool _showWeb = false;
  bool _allowSkip = false;
  int _step = 0;
  bool get _readingGrades => _stage == _Stage.grades;
  String get _target => _readingGrades ? genchGradeSheet : genchCourseTable;
  void _reset() {
    _stage = _Stage.schedule;
    _schedule = _grades = null;
    _allowSkip = false;
    _step = 0;
  }

  void _help(String status) {
    setState(() {
      _showWeb = true;
      _status = status;
      _allowSkip = _readingGrades && _schedule != null;
    });
  }

  void _watchLoad() {
    final epoch = _navigation;
    _timer = Timer(const Duration(seconds: 25), () {
      if (_active(epoch)) _help('学校网页加载超时，请检查网络或返回工作台重试。');
    });
  }

  String get _name => widget.grades ? '成绩' : '课表';
  String get _manualStatus => _manualHelp.replaceAll('课表', _name);
  String get _mobileStatus =>
      widget.grades ? '请点「电脑版工作台」，再进入教务系统查看成绩。' : _mobileHelp;
  bool _onTable = false;
  WebViewController? _controller;
  Timer? _timer;
  int _navigation = 0;
  bool _failed = false;
  String _host = Uri.parse(genchPortal).host;
  String _status = '正在打开建桥工作台…';
  bool _inPortal = false;
  bool _offerDesktop = false;
  bool _desktopTried = false;
  bool _forwarded = false;
  bool _manual = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _timer?.cancel();
    _navigation++;
  }

  Future<void> _open() async {
    try {
      final controller = WebViewController();
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (isGenchPage(request.url) || !request.isMainFrame) {
              return NavigationDecision.navigate;
            }
            if (mounted) showCampusToast(context, '仅支持学校网页，请返回工作台');
            return NavigationDecision.prevent;
          },
          onPageStarted: (url) {
            _stop();
            if (!mounted || !isGenchPage(url)) return;
            _watchLoad();
            setState(() {
              _allowSkip = false;
              _host = Uri.parse(url).host;
              _onTable = false;
              _inPortal = false;
              _offerDesktop = false;
              _failed = false;
              _status = '正在打开学校网页…';
            });
          },
          onPageFinished: _loaded,
          onWebResourceError: (error) {
            if (mounted && error.isForMainFrame == true) _failure();
          },
        ),
      );
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!mounted) return;
      setState(() => _controller = controller);
      await _navigate(genchPortal);
    } catch (_) {
      if (mounted) _failure();
    }
  }

  void _failure() {
    _stop();
    setState(() {
      _failed = true;
      _showWeb = true;
      _allowSkip = _readingGrades && _schedule != null;
      _status = '请检查网络后返回工作台重试。';
    });
  }

  Future<void> _navigate(String target, {bool manual = false}) async {
    _stop();
    setState(() {
      if (target == genchPortal || target == _desktop) _reset();
      _forwarded = target == _target;
      _step = _forwarded
          ? _stage.index + 2
          : target == _desktop
          ? 1
          : 0;
      _showWeb = manual;
      _allowSkip = false;
      if (target == _desktop) _desktopTried = true;
      _signingIn = false;
      if (target == genchPortal && !manual) {
        _desktopTried = false;
        _reauthTried = false;
      }
      _manual = manual;
      _inPortal = false;
      _offerDesktop = false;
      _onTable = false;
      _failed = false;
      _status = !_forwarded
          ? '正在打开建桥工作台…'
          : _readingGrades
          ? '正在打开我的成绩…'
          : widget.grades || _stage == _Stage.verify
          ? '正在核对工作台账号…'
          : '正在打开我的课表…';
    });
    _watchLoad();
    final epoch = _navigation;
    try {
      await _controller!.loadRequest(Uri.parse(target));
    } catch (_) {
      if (_active(epoch)) _failure();
    }
  }

  void _showSignIn() {
    setState(() {
      // 只在真实的统一认证页面允许重新开始；刷新登录页不消耗重试次数。
      if (!_signingIn &&
          (_forwarded ||
              _desktopTried ||
              _manual ||
              _stage != _Stage.schedule)) {
        _manual = _reauthTried;
        _reauthTried = true;
      }
      _signingIn = true;
      _forwarded = false;
      _desktopTried = false;
      _inPortal = _offerDesktop = _onTable = false;
      _reset();
      _showWeb = true;
      _status = _manual
          ? '学校再次要求认证，请登录后手动进入教务系统。'
          : '请在校方页面完成统一身份认证，登录后将自动继续同步。';
    });
  }

  void _loaded(String url) {
    if (!mounted || _failed || !isGenchPage(url)) return;
    _stop();
    final uri = Uri.parse(url);
    if (uri.origin + uri.path == _signIn) {
      _showSignIn();
      return;
    }
    if (_signingIn &&
        !_manual &&
        (isGenchGradeSheet(url) || uri.origin + uri.path == genchGradeSheet)) {
      // 校方可能直接返回先前的成绩单，仍需先重新核对课表抬头。
      unawaited(_navigate(genchCourseTable));
      return;
    }
    if (_readingGrades ? isGenchGradeSheet(url) : isGenchTimetable(url)) {
      _onTable = true;
      if (_signingIn && _manual) {
        _help('学校再次要求认证。请确认当前账号后点「重新读取」。');
        return;
      }
      if (_signingIn) _showWeb = false;
      _startReading();
      return;
    }
    if (uri.origin == 'https://eams.gench.edu.cn') {
      if (_readingGrades && uri.origin + uri.path == genchGradeSheet) {
        // 学校可能先显示跳转页，再落到当前学生的成绩单。
        final epoch = _navigation;
        setState(() => _status = '正在等待学校打开成绩单…');
        _timer = Timer(const Duration(seconds: 15), () {
          if (_active(epoch)) _help('未能打开成绩单，请返回工作台重试。');
        });
      } else if (!_manual && !_forwarded && uri.path == '/student/home') {
        unawaited(_navigate(_target));
      } else if (_forwarded || uri.path.toLowerCase().contains('login')) {
        // 返回可手动进入教务的电脑版，避免重新落入手机工作台。
        unawaited(_navigate(_desktop, manual: true));
      } else {
        _reset();
        _help('请返回工作台，重新进入教务系统。');
      }
      return;
    }
    final desktop = uri.origin + uri.path == _desktop;
    setState(() {
      // 未经过统一认证便退回工作台：不要循环自动打开教务。
      if (_forwarded) _manual = true;
      _reset();
      _inPortal = desktop;
      if (desktop) _desktopTried = true;
      _offerDesktop =
          !desktop &&
          uri.origin == 'https://my.gench.edu.cn' &&
          RegExp(r'^/FAP5\.Portal/[^/]+\.html$').hasMatch(uri.path);
      if (desktop || _offerDesktop) _signingIn = false;
      _showWeb = _manual || (!desktop && (!_offerDesktop || _desktopTried));
      _step = desktop ? 1 : 0;
      if (desktop) {
        _status = _manual ? _manualStatus : '正在打开「教学培养 → 教务系统」…';
      } else if (_offerDesktop) {
        _status = _desktopTried || _manual ? _mobileStatus : '正在识别手机版工作台…';
      } else {
        _status = '请用建桥工作台账号完成统一身份认证。';
      }
    });
    if (!_manual && (desktop || (_offerDesktop && !_desktopTried))) {
      unawaited(_watchPortal(_navigation, desktop: desktop));
    }
  }

  bool _active(int epoch) =>
      mounted &&
      epoch == _navigation &&
      ModalRoute.of(context)?.isCurrent == true;

  // 工作台菜单异步渲染。仅在已确认的工作台首页点菜单，登录页不运行脚本。
  Future<void> _watchPortal(int epoch, {required bool desktop}) async {
    void fallback() {
      if (!_active(epoch)) return;
      setState(() {
        _showWeb = true;
        _manual = desktop;
        _status = desktop ? _manualStatus : _mobileStatus;
      });
    }

    try {
      final source = await rootBundle.loadString('tool/gench_portal.js');
      Future<void> check(int step, int remaining) async {
        if (!_active(epoch)) return;
        try {
          final action = desktop
              ? 'advanceGenchPortal($step, location)'
              : 'isGenchMobileHome(location)';
          final value = await _controller!
              .runJavaScriptReturningResult(
                '(() => {\n$source\nreturn $action;\n})()',
              )
              .timeout(const Duration(seconds: 5));
          if (!_active(epoch)) return;
          if (!desktop && value == true) {
            await _navigate(_desktop);
            return;
          }
          final next = desktop ? int.tryParse(value.toString()) ?? -1 : 0;
          if (desktop && next == 3 && step == 2) {
            await _navigate(_target);
            return;
          }
          if (const {0, 1, 2, 4}.contains(next) && remaining > 1) {
            if (next == 2 && step != 2) {
              setState(() => _status = '正在等待工作台加载内嵌教务…');
            }
            _timer = Timer(
              const Duration(milliseconds: 600),
              () => check(next, remaining - 1),
            );
            return;
          }
        } catch (_) {
          // 网页切换或菜单不可用时交还操作权，不能猜测教务已登录。
        }
        fallback();
      }

      await check(0, 35);
    } catch (_) {
      fallback();
    }
  }

  void _startReading() {
    _stop();
    _signingIn = false;
    setState(() {
      _allowSkip = false;
      _step = _stage.index + 2;
      _status = _readingGrades
          ? '正在读取各学期成绩和总平均绩点…'
          : widget.grades || _stage == _Stage.verify
          ? '正在核对工作台账号…'
          : '正在读取全部周次和实验课…';
    });
    unawaited(_watch(_navigation));
  }

  // 成绩页没有学号，只有前后两次独立加载的课表抬头一致才交回成绩。
  void _advance(String result) {
    _stop();
    if (_readingGrades) {
      _grades = result;
      _stage = _Stage.verify;
      unawaited(_navigate(genchCourseTable));
      return;
    }
    final data = jsonDecode(result);
    final id = data is Map ? data['studentId'] : null;
    if (id is! String || !RegExp(r'^[0-9]{6,16}$').hasMatch(id)) {
      _help('无法核对学号，请返回工作台重试。');
      return;
    }
    final expected = _studentId ?? widget.expectedStudentId;
    if (expected != null && id != expected) {
      _reset();
      _onTable = false;
      _help('工作台账号不一致，未保存数据。请切换到正确账号后重试。');
      return;
    }
    if (_stage == _Stage.verify) {
      _finish();
      return;
    }
    _studentId = id;
    if (!widget.grades) {
      if (data['table'] is! String) {
        _help('课表未读取完整，请重试。');
        return;
      }
      _schedule = data['table'] as String;
    }
    _stage = _Stage.grades;
    unawaited(_navigate(genchGradeSheet));
  }

  void _finish() {
    _stop();
    Navigator.pop(
      context,
      GenchTransfer(
        studentId: _studentId!,
        schedule: _schedule,
        grades: _grades,
      ),
    );
  }

  Future<void> _watch(int epoch) async {
    try {
      final script = await _tableReader(
        grades: _readingGrades,
        idOnly: widget.grades || _stage == _Stage.verify,
      );
      final reader = GenchTableReader();
      Future<void> check(int remaining) async {
        if (!_active(epoch)) return;
        Object value;
        try {
          value = await _controller!
              .runJavaScriptReturningResult(script)
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          // 页面正在替换或 DOM 尚未就绪，下次须重新取得两次一致的结果。
          value = '';
        }
        if (!mounted || !_active(epoch)) return;
        final result = reader.accept(value);
        if (result != null) {
          try {
            _advance(result);
          } on FormatException {
            _help('校方页面格式有变，请重新读取。');
          }
          return;
        }
        if (remaining > 1) {
          _timer = Timer(
            const Duration(milliseconds: 600),
            () => check(remaining - 1),
          );
          return;
        }
        _help(
          _readingGrades
              ? '未读到完整成绩单。请确认有已公布成绩、未筛选学期，再点「重新读取」。'
              : widget.grades || _stage == _Stage.verify
              ? '未读到课表抬头的学号，请返回工作台重试。'
              : '未读到完整课表。请确认全部周次、含实验，再点「重新读取」。',
        );
      }

      await check(25);
    } catch (_) {
      if (_active(epoch)) _help('无法载入$_name解析器，请返回重试。');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: '返回',
        onPressed: () => Navigator.pop(context),
        icon: const CampusIcon(CampusIcons.back),
      ),
      title: Text(
        _showWeb
            ? _host
            : widget.grades
            ? '同步成绩'
            : '同步课表与成绩',
      ),
    ),
    body: Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: !_showWeb,
          child: ExcludeSemantics(
            excluding: !_showWeb,
            child: IgnorePointer(
              ignoring: !_showWeb,
              child: SafeArea(
                child: Column(
                  children: [
                    Expanded(
                      child: _failed
                          ? Center(
                              child: Text(
                                widget.grades
                                    ? '工作台打开失败，请返回重试。'
                                    : '工作台打开失败，请返回使用电脑导入。',
                              ),
                            )
                          : _controller == null
                          ? const SizedBox.shrink()
                          : WebViewWidget(
                              controller: _controller!,
                              gestureRecognizers: {
                                Factory<OneSequenceGestureRecognizer>(
                                  EagerGestureRecognizer.new,
                                ),
                              },
                            ),
                    ),
                    if (_showWeb) ...[
                      Padding(
                        padding: const EdgeInsets.all(CampusGap.small),
                        child: Text(_status, textAlign: TextAlign.center),
                      ),
                      Wrap(
                        spacing: CampusGap.medium,
                        children: [
                          TextButton(
                            onPressed: _controller == null
                                ? null
                                : () => _navigate(genchPortal),
                            child: const Text('返回工作台'),
                          ),
                          if (_offerDesktop && !_failed)
                            TextButton(
                              onPressed: () =>
                                  _navigate(_desktop, manual: _manual),
                              child: const Text('电脑版工作台'),
                            ),
                          if (_allowSkip)
                            TextButton(
                              onPressed: _finish,
                              child: const Text('仅保存课表'),
                            ),
                          if (_onTable && !_failed)
                            FilledButton(
                              onPressed: _startReading,
                              child: const Text('重新读取'),
                            ),
                          if (_inPortal && _manual && !_failed)
                            FilledButton(
                              onPressed: () => _navigate(_target),
                              child: Text('已进入教务，读取$_name'),
                            ),
                        ],
                      ),
                      const SizedBox(height: CampusGap.small),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!_showWeb)
          GenchProgress(
            status: _status,
            step: _step,
            gradesOnly: widget.grades,
            onCancel: () => Navigator.pop(context),
            onShowWeb: () => setState(() => _showWeb = true),
          ),
      ],
    ),
  );
}

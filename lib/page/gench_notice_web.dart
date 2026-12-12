import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/page/gench_notice_reader.dart';
import 'package:superxd/page/gench_webview.dart';

bool _portal(String url) {
  if (!isGenchPage(url)) return false;
  final uri = Uri.parse(url);
  return uri.origin == 'https://my.gench.edu.cn' &&
      RegExp(r'^/FAP5\.Portal/[^/]+\.html$').hasMatch(uri.path);
}

NavigationDecision _navigation(NavigationRequest request) =>
    !request.isMainFrame || isGenchPage(request.url)
    ? NavigationDecision.navigate
    : NavigationDecision.prevent;

const _offline = NoticeProblem('暂时无法连接工作台，请检查网络。本机公告仍可阅读。');
const _signIn = NoticeProblem('工作台登录已过期，请重新登录。', login: true);

// 仅在同步时加载校方页面。列表和阅读页始终为 Flutter 控件。
class NoticeWeb {
  NoticeWeb(this._active);
  final bool Function() _active;
  final controller = WebViewController();
  bool _ready = false;
  bool _closed = false;
  NoticeProblem? _error;
  late String _script;
  int _navigationId = 0;
  int? _verified;

  Future<List<GenchNotice>> fetch(String owner, GenchNotice? selected) async {
    try {
      return await _load(owner, selected).timeout(const Duration(seconds: 45));
    } finally {
      _closed = true;
    }
  }

  Future<List<GenchNotice>> _load(String owner, GenchNotice? selected) async {
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: _navigation,
        onPageStarted: (_) {
          _navigationId++;
          _ready = false;
          _error = null;
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame == true) _error = _offline;
        },
        onPageFinished: (url) {
          if (_portal(url)) {
            _ready = true;
          } else if (isGenchPage(url) &&
              (url.contains('IdentityServer/') ||
                  Uri.parse(url).host != 'my.gench.edu.cn')) {
            _error = _signIn;
          }
        },
      ),
    );
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    _script = (await Future.wait(
      [
        'tool/gench_portal.js',
        'tool/gench_notices.js',
      ].map((path) => rootBundle.loadString(path)),
    )).join('\n');
    _check();
    await controller.loadRequest(Uri.parse(genchPortal));
    return GenchNoticeReader(_step).fetch(owner, selected);
  }

  void _check() {
    if (_closed || !_active()) throw const NoticeProblem('同步已取消。');
    if (_error case final error?) throw error;
    if (_verified != null && _verified != _navigationId) throw _signIn;
  }

  Future<NoticeMap> _step(NoticeMap command) async {
    _check();
    if (!_ready) return {'state': 'wait'};
    if (_verified == null && command['step'] != 'home') throw _signIn;
    final epoch = _navigationId;
    final args = jsonEncode(command);
    final result = await controller
        .runJavaScriptReturningResult(
          '(() => {\n$_script\nreturn JSON.stringify(noticeStep(location,$args));\n})()',
        )
        .timeout(const Duration(seconds: 5));
    _check();
    if (epoch != _navigationId || result.toString().length > 800000) {
      throw GenchNoticeReader.unavailable;
    }
    final raw = result.toString();
    final text = raw.startsWith('"') ? jsonDecode(raw) as String : raw;
    final data = jsonDecode(text) as NoticeMap;
    if (command['step'] == 'home' && data['state'] == 'opened') {
      _verified = epoch;
    }
    return data;
  }
}

// 仅在用户主动选择重新认证时显示。登录页不注入脚本，也不接触密码或验证码。
class NoticeLogin extends StatefulWidget {
  const NoticeLogin({super.key});
  @override
  State<NoticeLogin> createState() => _NoticeLoginState();
}

class _NoticeLoginState extends State<NoticeLogin> {
  WebViewController? _web;
  bool _failed = false;
  bool _done = false;
  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      final web = WebViewController();
      await web.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _navigation,
          onPageFinished: (url) {
            if (mounted && !_done && _portal(url)) {
              _done = true;
              Navigator.of(context).pop(true);
            }
          },
          onWebResourceError: (e) {
            if (mounted && e.isForMainFrame == true) {
              setState(() => _failed = true);
            }
          },
        ),
      );
      await web.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!mounted) return;
      setState(() => _web = web);
      await web.loadRequest(Uri.parse(genchPortal));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('登录建桥工作台')),
    body: SafeArea(
      child: _failed
          ? Center(
              child: TextButton(
                onPressed: () {
                  setState(() {
                    _failed = false;
                    _web = null;
                  });
                  unawaited(_open());
                },
                child: const Text('登录页加载失败，点此重试'),
              ),
            )
          : _web == null
          ? const SizedBox.shrink()
          : WebViewWidget(controller: _web!),
    ),
  );
}

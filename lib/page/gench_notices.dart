import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:superxd/page/gench_webview.dart';
import 'package:superxd/theme/campus_transitions.dart';

// 只在用户打开消息后展示校方网页。列表、详情、已读状态均由学校维护。
class GenchNotices extends StatefulWidget {
  const GenchNotices({super.key});

  @override
  State<GenchNotices> createState() => _GenchNoticesState();
}

class _GenchNoticesState extends State<GenchNotices> {
  WebViewController? _web;
  Timer? _timeout;
  Timer? _retry;
  int _epoch = 0;
  bool _started = false;
  bool _loading = true;
  bool _failed = false;
  bool _locate = true;
  String _hint = 'my.gench.edu.cn';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) {
      _retry?.cancel();
      return;
    }
    if (_started) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _started || !TickerMode.valuesOf(context).enabled) return;
      _started = true;
      unawaited(_refresh());
    });
  }

  void _stop() {
    _epoch++;
    _timeout?.cancel();
    _retry?.cancel();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _error() {
    if (!mounted) return;
    _stop();
    setState(() {
      _failed = true;
      _loading = false;
    });
  }

  void _start(String url) {
    if (!mounted) return;
    _stop();
    _timeout = Timer(const Duration(seconds: 25), _error);
    setState(() {
      _hint = Uri.tryParse(url)?.host ?? '';
      _failed = false;
      _loading = true;
    });
  }

  Future<void> _refresh() async {
    _locate = true;
    _start(genchPortal);
    try {
      if (_web == null) {
        final controller = WebViewController();
        await controller.setNavigationDelegate(
          NavigationDelegate(
            onNavigationRequest: (request) {
              if (!request.isMainFrame || isGenchPage(request.url)) {
                return NavigationDecision.navigate;
              }
              if (mounted) showCampusToast(context, '仅支持校方网页');
              return NavigationDecision.prevent;
            },
            onPageStarted: _start,
            onPageFinished: _finish,
            onWebResourceError: (error) {
              if (error.isForMainFrame == true) _error();
            },
          ),
        );
        await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
        if (!mounted) return;
        setState(() => _web = controller);
      }
      await _web!.loadRequest(Uri.parse(genchPortal));
    } catch (_) {
      _error();
    }
  }

  void _finish(String url) {
    if (!mounted || _failed || !isGenchPage(url)) return;
    _stop();
    final uri = Uri.parse(url);
    setState(() {
      _loading = false;
      _hint = uri.host;
    });
    if (!_locate ||
        uri.origin != 'https://my.gench.edu.cn' ||
        !RegExp(r'^/FAP5\.Portal/[^/]+\.html$').hasMatch(uri.path)) {
      return;
    }
    unawaited(_openList(_epoch, 10));
  }

  Future<void> _openList(int epoch, int remaining) async {
    try {
      final source = await rootBundle.loadString('tool/gench_portal.js');
      if (!mounted ||
          epoch != _epoch ||
          !_locate ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      final result = await _web!
          .runJavaScriptReturningResult(
            '(() => {\n$source\nreturn openGenchNotices(location);\n})()',
          )
          .timeout(const Duration(seconds: 4));
      if (epoch != _epoch) return;
      if (result == true) {
        _locate = false;
        return;
      }
      if (remaining > 0) {
        _retry = Timer(
          const Duration(milliseconds: 450),
          () => unawaited(_openList(epoch, remaining - 1)),
        );
        return;
      }
    } catch (_) {
      // 页面版本不匹配时不重定向，留在校方页面手动选择。
    }
    if (epoch == _epoch) setState(() => _hint = '请点工作台的「通知公告」');
  }

  Future<void> _back() async {
    _locate = false;
    _retry?.cancel();
    try {
      final web = _web;
      if (web == null) return;
      if (await web.canGoBack()) {
        await web.goBack();
      } else if (mounted) {
        await _refresh();
      }
    } catch (_) {
      _error();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                tooltip: '返回校方上一页',
                icon: const Icon(Icons.arrow_back_ios_new, size: 18),
                onPressed: _failed || _loading ? null : _back,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '通知公告',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      _hint == 'my.gench.edu.cn'
                          ? '$_hint · 以工作台当前账号为准'
                          : _hint,
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新公告',
                icon: const Icon(Icons.refresh),
                onPressed: _loading ? null : _refresh,
              ),
            ],
          ),
          SizedBox(
            height: 2,
            child: _loading ? const LinearProgressIndicator() : null,
          ),
          Expanded(
            child: _failed
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('校内公告暂时无法加载，请检查网络'),
                        TextButton(
                          onPressed: _refresh,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  )
                : _web == null
                ? const SizedBox.shrink()
                : WebViewWidget(
                    controller: _web!,
                    gestureRecognizers: {
                      Factory<OneSequenceGestureRecognizer>(
                        EagerGestureRecognizer.new,
                      ),
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

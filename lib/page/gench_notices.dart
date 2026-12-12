import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/gateway/account_access.dart';
import 'package:superxd/page/gench_notice_reader.dart';
import 'package:superxd/page/gench_notice_views.dart';
import 'package:superxd/page/gench_notice_web.dart';
import 'package:superxd/theme/campus_transitions.dart';

class GenchNotices extends StatefulWidget {
  const GenchNotices({
    super.key,
    required this.account,
    this.selected,
    this.onSaved,
  });
  final AccountAccess account;
  final GenchNotice? selected;
  final ValueChanged<GenchInbox>? onSaved;

  @override
  State<GenchNotices> createState() => _GenchNoticesState();
}

class _GenchNoticesState extends State<GenchNotices> {
  late final _owner = widget.account.activeSession?.loginId ?? '';
  late final _generation = widget.account.generation;
  late GenchNotice? _notice = widget.selected;
  GenchInbox _inbox = const GenchInbox();
  bool _busy = false;
  bool _opened = false;
  bool _resumeSync = false;
  bool _visible = false;
  NoticeProblem? _problem;
  NoticeWeb? _web;

  bool get _current =>
      mounted &&
      widget.account.generation == _generation &&
      widget.account.activeSession?.loginId == _owner;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasVisible = _visible;
    _visible = TickerMode.valuesOf(context).enabled;
    if (!_visible || wasVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current || !_visible || _busy) return;
      if (_resumeSync) {
        unawaited(_sync());
      } else if (_notice case final selected?) {
        if (_opened) return;
        _opened = true;
        if (selected.body.isEmpty || !selected.read) unawaited(_sync());
      } else {
        unawaited(_load());
      }
    });
  }

  Future<void> _load() async {
    if (!RegExp(r'^[0-9]{6,16}$').hasMatch(_owner)) return;
    setState(() => _busy = true);
    try {
      final cache = await widget.account.readGenchNotices();
      if (!_current) return;
      setState(() {
        _inbox = cache;
        _busy = false;
      });
      final last = cache.syncedAt;
      if (_visible &&
          _problem?.login != true &&
          last != null &&
          DateTime.now().difference(last) > const Duration(minutes: 10)) {
        unawaited(_sync());
      }
    } catch (_) {
      if (_current) {
        setState(() {
          _problem = const NoticeProblem('无法打开本机公告，请重试。');
          _busy = false;
        });
      }
    }
  }

  Future<void> _sync() async {
    if (!_current || _busy || !_visible) return;
    _resumeSync = false;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final web = NoticeWeb(() => _current && _visible);
      setState(() => _web = web);
      final rows = await web.fetch(_owner, _notice);
      if (!_current) return;
      final saved = await widget.account.saveGenchNotices(
        rows,
        expectedGeneration: _generation,
        sync: _notice == null,
      );
      if (!_current) return;
      if (_notice != null) {
        _notice =
            saved.items.where((item) => item.id == _notice!.id).firstOrNull ??
            rows.single;
        widget.onSaved?.call(saved);
        if (!_notice!.read) {
          _problem = const NoticeProblem('正文已保存，校方尚未确认已读，可重试。');
        }
      } else {
        _inbox = saved;
      }
    } on NoticeProblem catch (e) {
      _problem = e;
    } catch (_) {
      _problem = const NoticeProblem('公告同步失败，已保留本机内容，请稍后重试。');
    } finally {
      if (mounted) {
        setState(() {
          _web = null;
          _busy = false;
        });
      }
    }
  }

  Future<void> _login() async {
    final ok = await Navigator.of(context, rootNavigator: true).push<bool>(
      CampusPageRoute(name: 'NoticeLogin', builder: (_) => const NoticeLogin()),
    );
    if (ok == true && _current) {
      _resumeSync = true;
      if (_visible) await _sync();
    }
  }

  void _open(GenchNotice notice) {
    if (!_current || (_busy && (!notice.read || notice.body.trim().isEmpty))) {
      return;
    }
    Navigator.of(context, rootNavigator: true).push(
      CampusPageRoute<void>(
        name: 'GenchNoticeArticle',
        builder: (_) => GenchNotices(
          account: widget.account,
          selected: notice,
          onSaved: (saved) {
            if (_current) setState(() => _inbox = saved);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_current || !RegExp(r'^[0-9]{6,16}$').hasMatch(_owner)) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text('请先在「今天」同步个人课表，核对学号后再同步公告。'),
        ),
      );
    }
    final login = _problem?.login == true ? _login : null;
    final page = switch (_notice) {
      final item? => GenchNoticeArticle(
        notice: item,
        busy: _busy,
        hint: _problem?.message,
        onRetry: _sync,
        onLogin: login,
      ),
      null => GenchNoticeList(
        inbox: _inbox,
        busy: _busy,
        hint: _problem?.message,
        onRefresh: _sync,
        onOpen: _open,
        onLogin: login,
      ),
    };
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_web case final web?)
          ExcludeSemantics(
            child: IgnorePointer(
              child: _notice == null
                  ? Offstage(child: WebViewWidget(controller: web.controller))
                  : WebViewWidget(controller: web.controller),
            ),
          ),
        if (_notice != null)
          ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
        page,
      ],
    );
  }
}

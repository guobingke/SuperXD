import 'package:flutter/material.dart';

import 'package:superxd/domain/campus_clock.dart';
import 'package:superxd/domain/campus_log.dart';
import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/theme/campus_glass_button.dart';
import 'package:superxd/theme/campus_icons.dart';
import 'package:superxd/theme/campus_palette.dart';
import 'package:superxd/theme/campus_refresh.dart';
import 'package:superxd/theme/campus_segmented.dart';
import 'package:superxd/theme/campus_surface.dart';
import 'package:superxd/theme/scroll_edge_fade.dart';

enum _Filter { all, unread, read }

class GenchNoticeList extends StatefulWidget {
  const GenchNoticeList({
    super.key,
    required this.inbox,
    required this.busy,
    required this.hint,
    required this.onRefresh,
    required this.onOpen,
    this.onLogin,
  });

  final GenchInbox inbox;
  final bool busy;
  final String? hint;
  final Future<void> Function() onRefresh;
  final ValueChanged<GenchNotice> onOpen;
  final VoidCallback? onLogin;

  @override
  State<GenchNoticeList> createState() => _GenchNoticeListState();
}

class _GenchNoticeListState extends State<GenchNoticeList> {
  _Filter _filter = _Filter.all;
  bool _refreshing = false;
  bool _failed = false;
  bool get _busy => widget.busy || _refreshing;

  // 同步期间仍能离线阅读；未读公告即使已有正文，也需要校方确认已读。
  bool _canOpen(GenchNotice notice) => !_busy || (notice.read && notice.body.trim().isNotEmpty);

  // 工具栏按钮和下拉共用同一操作，外层的 busy 尚未重建时也只允许一次。
  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _refreshing = true;
      _failed = false;
    });
    try {
      await widget.onRefresh();
    } catch (error) {
      campusLog('[GenchNotices] action=refresh errorType=${error.runtimeType}');
      _failed = true;
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.paddingOf(context).bottom;
    final items = widget.inbox.items;
    final visible = switch (_filter) {
      _Filter.all => items,
      _Filter.unread => items.where((item) => !item.read).toList(),
      _Filter.read => items.where((item) => item.read).toList(),
    };
    return CampusScrollFade(
      bottom: inset,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              CampusRefreshControl(onRefresh: _refresh),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                sliver: SliverToBoxAdapter(child: _header(context)),
              ),
              if (visible.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: CampusSliverCard(
                    sliver: SliverList.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, index) {
                        final notice = visible[index];
                        return CampusCardRow(
                          key: ValueKey(notice.id),
                          first: index == 0,
                          last: index == visible.length - 1,
                          child: _NoticeRow(
                            notice: notice,
                            onTap: _canOpen(notice)
                                ? () {
                                    if (_canOpen(notice)) widget.onOpen(notice);
                                  }
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
                )
              else if (items.isNotEmpty ||
                  (widget.inbox.syncedAt != null && !_busy && _hint == null && widget.onLogin == null))
                SliverToBoxAdapter(child: _empty(context)),
              SliverToBoxAdapter(child: SizedBox(height: 16 + inset)),
            ],
          ),
        ),
      ),
    );
  }

  String? get _hint => widget.hint ?? (_failed ? '公告同步失败，请稍后重试。' : null);

  Widget _header(BuildContext context) {
    final syncedAt = widget.inbox.syncedAt;
    final items = widget.inbox.items;
    final first = syncedAt == null && items.isEmpty;
    final unread = items.where((notice) => !notice.read).length;
    final colors = CampusPalette.of(context);
    final status = _busy
        ? '正在同步公告…'
        : syncedAt == null
        ? '尚未同步'
        : '最近同步 ${formatCampusRelative(syncedAt.toIso8601String())}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('通知公告', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Semantics(
                    liveRegion: true,
                    child: Text(status, style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant)),
                  ),
                ],
              ),
            ),
            if (!first)
              IconButton(
                tooltip: '刷新公告',
                onPressed: _busy ? null : _refresh,
                icon: const CampusIcon(CampusIcons.sync),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (first) ...[
          CampusSurface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('按账号将公告存到本机。点开未读公告时，校方也会记为已读。', style: TextStyle(height: 1.6)),
                if (_hint == null && widget.onLogin == null) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    style: campusProminent,
                    onPressed: _busy ? null : _refresh,
                    icon: const CampusIcon(CampusIcons.sync),
                    label: const Text('同步公告'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (!_busy && (_hint != null || widget.onLogin != null))
          _NoticeHint(message: _hint ?? '请先登录建桥工作台。', onRetry: _refresh, onLogin: widget.onLogin),
        if (items.isNotEmpty) ...[
          CampusSegmented<_Filter>(
            values: _Filter.values,
            selected: _filter,
            label: (filter) => switch (filter) {
              _Filter.all => '全部 ${items.length}',
              _Filter.unread => '未读 $unread',
              _Filter.read => '已读 ${items.length - unread}',
            },
            onSelected: (filter) => setState(() => _filter = filter),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _empty(BuildContext context) {
    final colors = CampusPalette.of(context);
    return Padding(
      padding: const EdgeInsets.all(36),
      child: Column(
        children: [
          CampusIcon(CampusIcons.letter, size: 34, color: colors.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(switch (_filter) {
            _Filter.all => '暂无公告',
            _Filter.unread => '暂无未读公告',
            _Filter.read => '暂无已读公告',
          }, style: TextStyle(color: colors.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _NoticeRow extends StatelessWidget {
  const _NoticeRow({required this.notice, required this.onTap});
  final GenchNotice notice;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = CampusPalette.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: notice.read ? '已读' : '未读',
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 16, 16),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 8,
                child: notice.read
                    ? null
                    : DecoratedBox(
                        decoration: BoxDecoration(color: colors.accent, shape: BoxShape.circle),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      notice.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: notice.read ? colors.onSurfaceVariant : colors.onSurface,
                        fontSize: 16,
                        fontWeight: notice.read ? FontWeight.w400 : FontWeight.w600,
                        height: 1.45,
                      ),
                    ),
                    _NoticeMeta(notice),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CampusIcon(CampusIcons.next, size: 18, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoticeMeta extends StatelessWidget {
  const _NoticeMeta(this.notice);
  final GenchNotice notice;

  @override
  Widget build(BuildContext context) {
    final fields = [notice.source.trim(), notice.date.trim()].where((text) => text.isNotEmpty);
    if (fields.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        children: [
          for (final field in fields)
            Text(field, style: TextStyle(fontSize: 14, color: CampusPalette.of(context).onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _NoticeHint extends StatelessWidget {
  const _NoticeHint({required this.message, required this.onRetry, this.onLogin});
  final String message;
  final VoidCallback onRetry;
  final VoidCallback? onLogin;

  @override
  Widget build(BuildContext context) => CampusSurface(
    margin: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(liveRegion: true, child: Text(message)),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: onLogin ?? onRetry,
          icon: CampusIcon(onLogin == null ? CampusIcons.sync : CampusIcons.login),
          label: Text(onLogin == null ? '重试' : '登录工作台'),
        ),
      ],
    ),
  );
}

class GenchNoticeArticle extends StatelessWidget {
  const GenchNoticeArticle({
    super.key,
    required this.notice,
    required this.busy,
    required this.hint,
    required this.onRetry,
    this.onLogin,
  });

  final GenchNotice notice;
  final bool busy;
  final String? hint;
  final VoidCallback onRetry;
  final VoidCallback? onLogin;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: '返回',
        icon: const CampusIcon(CampusIcons.back),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      title: const Text('公告详情'),
    ),
    body: CampusScrollFade(
      child: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: _content(context)),
        ),
      ),
    ),
  );

  Widget _content(BuildContext context) {
    final hasBody = notice.body.trim().isNotEmpty;
    final colors = CampusPalette.of(context);
    final helper = TextStyle(color: colors.onSurfaceVariant, fontSize: 14, height: 1.5);
    return ListView(
      padding: campusScrollPadding(context, const EdgeInsets.fromLTRB(20, 12, 20, 28)),
      children: [
        Text(
          notice.title,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(height: 1.4, fontWeight: FontWeight.w600),
        ),
        _NoticeMeta(notice),
        const SizedBox(height: 16),
        if (busy)
          Semantics(liveRegion: true, child: const Text('正在加载正文…'))
        else if (hint != null || !hasBody || onLogin != null)
          _NoticeHint(
            message: hint ?? (onLogin == null ? '暂时没有可显示的正文。' : '请先登录建桥工作台。'),
            onRetry: onRetry,
            onLogin: onLogin,
          ),
        Text('保存在本机的正文可离线阅读。', style: helper),
        if (hasBody) ...[
          const SizedBox(height: 16),
          Divider(height: 1, color: colors.outlineSubtle),
          const SizedBox(height: 16),
          SelectionArea(
            child: Text(notice.body, style: TextStyle(fontSize: 17, height: 1.75, color: colors.onSurface)),
          ),
        ],
      ],
    );
  }
}

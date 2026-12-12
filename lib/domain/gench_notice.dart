class GenchNotice {
  const GenchNotice({
    required this.title,
    required this.date,
    required this.read,
    this.source = '',
    this.body = '',
    this.readTwin = false,
  });

  final String title;
  final String date;
  final bool read;
  final String source;
  final String body;
  // 同一列表里同时有同名未读、已读两条时，已读那条另存。这个标记不随阅读改变。
  final bool readTwin;

  // 日期允许缺失；标题长度区分标题或部门名中本身含有分隔符的情况。
  String get rowKey => '$date:${title.length}:$title:$source';
  static const readPrefix = 'read:';
  String get id => readTwin ? '$readPrefix$rowKey' : rowKey;
  static const maxBodyLength = 65536;

  GenchNotice copyWith({bool? read, String? body, bool? readTwin}) =>
      GenchNotice(
        title: title,
        date: date,
        source: source,
        read: read ?? this.read,
        body: body ?? this.body,
        readTwin: readTwin ?? this.readTwin,
      );

  void validate() {
    final day = date.length == 10
        ? DateTime.tryParse('${date}T00:00:00Z')
        : null;
    if ((date.isNotEmpty &&
            (day == null || day.toIso8601String().substring(0, 10) != date)) ||
        source.length > 160 ||
        title.length > 512 ||
        title.trim().isEmpty ||
        body.length > maxBodyLength) {
      throw const FormatException('公告日期、来源、标题或正文格式无效');
    }
  }
}

class GenchInbox {
  const GenchInbox({this.items = const [], this.syncedAt});

  static const limit = 100;
  final List<GenchNotice> items;
  final DateTime? syncedAt;

  GenchInbox merge(List<GenchNotice> updates, {DateTime? syncedAt}) {
    final byId = {for (final item in items) item.id: item};
    final order = <String>{};
    final rows = syncedAt == null ? updates : _resolveTwins(updates, byId);
    for (final item in rows) {
      item.validate();
      final id = item.id;
      if (syncedAt != null) order.add(id);
      final old = byId[id];
      if (old == null) {
        byId[id] = item;
      } else if ((!old.read && item.read) ||
          (item.body.isNotEmpty && item.body != old.body)) {
        byId[id] = old.copyWith(
          read: old.read || item.read,
          body: item.body.isEmpty ? old.body : item.body,
        );
      }
    }
    // 刷新时新列表在前；只更新正文或已读状态不移动公告。
    order.addAll(byId.keys);
    final ordered = [for (final id in order) byId[id]!];
    // 缺少日期的记录保留网页位置，不补造日期；其余位置按日倒序，同日稳定。
    final dated =
        ordered.indexed.where((row) => row.$2.date.isNotEmpty).toList()
          ..sort((a, b) {
            final date = b.$2.date.compareTo(a.$2.date);
            return date != 0 ? date : a.$1.compareTo(b.$1);
          });
    var next = 0;
    return GenchInbox(
      syncedAt: syncedAt ?? this.syncedAt,
      items: List.unmodifiable([
        for (final item in ordered.take(limit))
          item.date.isEmpty ? item : dated[next++].$2,
      ]),
    );
  }

  // 只在整表同步时区分同名公告。单条详情始终使用选择时的本机 id。
  Iterable<GenchNotice> _resolveTwins(
    List<GenchNotice> updates,
    Map<String, GenchNotice> byId,
  ) sync* {
    final unread = <String>{};
    final read = <String>{};
    for (final item in updates) {
      (item.read ? read : unread).add(item.rowKey);
    }
    // 达到上限时，旧的已读项可能在本次同步范围以外，不要复用它的正文。
    final conflicts = updates.length >= limit
        ? unread
        : read.intersection(unread);
    for (final key in conflicts) {
      final old = byId[key];
      if (old == null || !old.read) continue;
      final twin = old.copyWith(readTwin: true);
      if (!byId.containsKey(twin.id) || updates.length >= limit) {
        // 旧版只存了一条，已读正文只能留给已读项，不能继承给新的未读项。
        byId.remove(key);
        byId.putIfAbsent(twin.id, () => twin);
      }
    }
    for (final item in updates) {
      final key = item.rowKey;
      final twin = byId['${GenchNotice.readPrefix}$key'];
      if (read.contains(key) && unread.contains(key)) {
        yield item.copyWith(readTwin: item.read);
      } else if (twin != null && byId.containsKey(key)) {
        // 两条都变为已读时，标题和来源不再能定位正文。沿用本地两条，不能猜测顺序。
        yield byId[key]!;
        yield twin;
      } else {
        yield item;
      }
    }
  }
}

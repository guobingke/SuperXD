import 'package:superxd/domain/gench_notice.dart';

class NoticeProblem implements Exception {
  const NoticeProblem(this.message, {this.login = false});
  final String message;
  final bool login;
}

typedef NoticeMap = Map<String, dynamic>;
typedef NoticeStep = Future<NoticeMap> Function(NoticeMap request);

// 每次动作前重新从工作台首页核对身份。列表同步和用户点开的单条是两种不同操作。
class GenchNoticeReader {
  GenchNoticeReader(this._call, {Future<void> Function()? pause})
    : _pause = pause ?? _delay;
  final NoticeStep _call;
  final Future<void> Function() _pause;
  static Future<void> _delay() =>
      Future<void>.delayed(const Duration(milliseconds: 350));
  static const unavailable = NoticeProblem('暂时无法识别工作台公告，已保留本机记录，请稍后重试。');

  Future<NoticeMap> _wait(NoticeMap request, {int attempts = 24}) async {
    for (int n = 0; n < attempts; n++) {
      final data = await _call(request);
      if (data['state'] != 'wait') return data;
      await _pause();
    }
    throw unavailable;
  }

  Future<List<GenchNotice>> fetch(String owner, [GenchNotice? selected]) async {
    if (!RegExp(r'^[0-9]{6,16}$').hasMatch(owner)) {
      throw const NoticeProblem('请先从「今天」同步个人课表，核对学号后再同步公告。');
    }
    final home = await _wait({'step': 'home', 'owner': owner}, attempts: 60);
    if (home['state'] == 'wrong') {
      throw const NoticeProblem('工作台与当前学号不一致。请在「今天」核对登录账号，未保存本次内容。');
    }
    if (home['state'] != 'opened') throw unavailable;
    if (selected != null) return [await _open(selected)];
    final unread = await _rows(false, count: home['count'] as int?);
    if (unread.length >= GenchInbox.limit) return unread;
    final read = await _rows(true, limit: GenchInbox.limit - unread.length);
    return [...unread, ...read];
  }

  Future<List<GenchNotice>> _rows(
    bool read, {
    int? count,
    int limit = GenchInbox.limit,
    bool requireEnd = false,
  }) async {
    if (read) {
      final tab = await _wait({'step': 'tab', 'read': true});
      if (tab['state'] != 'tab') throw unavailable;
      await _pause();
    }
    var length = -1;
    var idle = 0;
    for (int n = 0; n < 32; n++) {
      final data = await _wait({'step': 'list', 'read': read});
      if (data['state'] != 'list' || data['read'] != read) throw unavailable;
      final raw = data['items'] as List;
      if (raw.length > GenchInbox.limit) throw unavailable;
      final rows = [
        for (final item in raw)
          GenchNotice(
            title: item['title'] as String,
            source: item['source'] as String,
            date: item['date'] as String,
            read: read,
          )..validate(),
      ];
      if (data['end'] == true ||
          (!requireEnd &&
              (rows.length >= limit ||
                  (count != null && count > 0 && rows.length >= count)))) {
        return rows.take(limit).toList();
      }
      if (rows.length >= limit) {
        if (read) return rows;
        throw const NoticeProblem('未读公告过多，无法唯一核对，请到工作台查看。');
      }
      idle = length == rows.length ? idle + 1 : 0;
      if (idle >= 5) {
        if (requireEnd ||
            rows.isEmpty ||
            (count != null && count > rows.length)) {
          throw unavailable;
        }
        return rows;
      }
      length = rows.length;
      await _call({'step': 'more', 'read': read});
      await _pause();
    }
    throw unavailable;
  }

  Future<GenchNotice> _open(GenchNotice item) async {
    item.validate();
    var read = item.read;
    var rows = await _rows(read, requireEnd: true);
    if (!read && !rows.any((x) => x.rowKey == item.rowKey)) {
      read = true;
      rows = await _rows(true, requireEnd: true);
    }
    if (rows.where((x) => x.rowKey == item.rowKey).length != 1) {
      throw const NoticeProblem('校方没有唯一匹配的公告，请刷新列表后再试。');
    }
    final target = {
      'title': item.title,
      'date': item.date,
      'source': item.source,
      'read': read,
    };
    final action = await _call({
      'step': 'select',
      'target': target,
      'read': read,
    });
    if (action['state'] != 'selected') throw unavailable;
    final detail = {'step': 'detail', 'target': target};
    final opened = await _wait(detail);
    if (opened['state'] != 'detail') throw unavailable;
    final body = (opened['body'] as String).trim();
    if (body.isEmpty || body.length > GenchNotice.maxBodyLength) {
      throw unavailable;
    }
    bool confirmed = read || opened['read'] == true;
    if (!confirmed) {
      try {
        // 只标记本次点击且已取得正文的这条。点击本身不等于校方确认。
        await _call({'step': 'mark', 'target': target});
        for (var n = 0; n < 6; n++) {
          await _pause();
          final status = await _call(detail);
          if (status['state'] == 'detail' && status['read'] == true) {
            confirmed = true;
            break;
          }
        }
      } on Exception {
        // 仍可离线阅读已取得的正文；保持未读，并在详情中允许用户重试。
        confirmed = false;
      }
    }
    return item.copyWith(body: body, read: confirmed);
  }
}

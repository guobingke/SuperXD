import 'package:sqflite/sqflite.dart';

import 'package:superxd/domain/compact_storage.dart';
import 'package:superxd/domain/gench_notice.dart';

// 每个账号各有一份。由 AppDatabase 在同一事务中核对个人库与会话后调用。
abstract final class GenchNoticeStore {
  static Future<void> create(Database db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS gench_notice (
  id TEXT PRIMARY KEY NOT NULL,
  position INTEGER NOT NULL,
  day TEXT NOT NULL,
  title TEXT NOT NULL,
  source TEXT NOT NULL,
  is_read INTEGER NOT NULL,
  body TEXT NOT NULL
)''');
    // 即使第一次同步没有公告，也能区分「已同步」和「从未同步」。
    await db.execute('''
CREATE TABLE IF NOT EXISTS gench_notice_sync (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  synced_at TEXT NOT NULL
)''');
  }

  static Future<GenchInbox> read(Transaction tx) async {
    final sync = await tx.query('gench_notice_sync', limit: 1);
    final rows = await tx.query(
      'gench_notice',
      orderBy: 'position',
      limit: GenchInbox.limit,
    );
    return GenchInbox(
      syncedAt: sync.isEmpty
          ? null
          : DateTime.parse(sync.single['synced_at'] as String),
      items: List.unmodifiable(
        rows.map(
          (row) => GenchNotice(
            date: row['day'] as String,
            title: row['title'] as String,
            source: row['source'] as String,
            read: row['is_read'] == 1,
            readTwin: (row['id'] as String).startsWith(GenchNotice.readPrefix),
            body: decodeCompactText(
              row['body'],
              maxExpandedBytes: 3 * GenchNotice.maxBodyLength,
            ),
          )..validate(),
        ),
      ),
    );
  }

  static Future<GenchInbox> save(
    Transaction tx,
    List<GenchNotice> items, {
    required DateTime? syncedAt,
  }) async {
    final current = await read(tx);
    final merged = current.merge(items, syncedAt: syncedAt?.toUtc());
    final previous = {for (final row in current.items.indexed) row.$2.id: row};
    final batch = tx.batch();
    for (final (index, item) in merged.items.indexed) {
      final id = item.id;
      final old = previous.remove(id);
      // 单纯改变排序时不重新压缩、写入正文。
      if (old != null && identical(old.$2, item)) {
        if (old.$1 != index) {
          batch.update(
            'gench_notice',
            {'position': index},
            where: 'id = ?',
            whereArgs: [id],
          );
        }
        continue;
      }
      batch.insert('gench_notice', {
        'id': id,
        'position': index,
        'day': item.date,
        'title': item.title,
        'source': item.source,
        'is_read': item.read ? 1 : 0,
        'body': encodeCompactText(item.body),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    for (final id in previous.keys) {
      batch.delete('gench_notice', where: 'id = ?', whereArgs: [id]);
    }
    if (syncedAt != null) {
      batch.insert('gench_notice_sync', {
        'id': 1,
        'synced_at': syncedAt.toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
    return merged;
  }
}

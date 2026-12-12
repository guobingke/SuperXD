import 'package:flutter_test/flutter_test.dart';
import 'package:superxd/domain/gench_notice.dart';
import 'package:superxd/page/gench_notice_reader.dart';

void main() {
  const notice = GenchNotice(
    title: '开学通知',
    source: '教务处',
    date: '',
    read: false,
  );
  const row = {'title': '开学通知', 'source': '教务处', 'date': ''};
  final calls = <String>[];
  GenchNoticeReader reader({
    bool confirm = true,
    bool mismatch = false,
    bool moved = false,
    bool twin = false,
  }) => GenchNoticeReader((request) async {
    final step = request['step'] as String;
    calls.add(step);
    final read = request['read'] == true;
    return switch (step) {
      'home' => {
        'state': mismatch ? 'wrong' : 'opened',
        'count': moved ? 0 : 1,
      },
      'list' => {
        'state': 'list',
        'read': read,
        'end': true,
        'items': (twin || read == moved)
            ? [row]
            : const <Map<String, String>>[],
      },
      'tab' => {'state': 'tab'},
      'select' => {'state': 'selected'},
      'detail' => {
        'state': 'detail',
        'body': '公告正文',
        'read': confirm && calls.contains('mark'),
      },
      'mark' => {'state': 'marked'},
      _ => throw StateError(step),
    };
  }, pause: () async {});
  test('列表同步不打开详情、不点已读', () async {
    final list = await reader().fetch('0012345');
    expect(list.single.id, notice.id);
    expect(list.single.read, isFalse);
    expect(calls, isNot(contains('select')));
    expect(calls, isNot(contains('mark')));
  });
  test('身份不一致停止', () async {
    calls.clear();
    await expectLater(
      reader(mismatch: true).fetch('0012345'),
      throwsA(isA<NoticeProblem>()),
    );
    expect(calls, ['home']);
  });
  test('点开指定公告只发起一次标记，校方确认后才显示已读', () async {
    calls.clear();
    final item = (await reader().fetch('0012345', notice)).single;
    expect(item.read, isTrue);
    expect(item.body, '公告正文');
    expect(calls.where((c) => c == 'mark'), hasLength(1));
  });
  test('标记无确认时保存正文但不能谎报成功', () async {
    calls.clear();
    final item = (await reader(confirm: false).fetch('0012345', notice)).single;
    expect(item.read, isFalse);
    expect(item.body, '公告正文');
    expect(calls.where((c) => c == 'mark'), hasLength(1));
  });
  test('校方未确认时，不能拿已读栏里的同名公告当成功回执', () async {
    calls.clear();
    final item = (await reader(
      confirm: false,
      twin: true,
    ).fetch('0012345', notice)).single;
    expect(item.read, isFalse);
    expect(item.body, '公告正文');
  });
  test('校方已读时改从已读页查找，不再发起标记', () async {
    calls.clear();
    final item = (await reader(moved: true).fetch('0012345', notice)).single;
    expect(item.read, isTrue);
    expect(calls, isNot(contains('mark')));
  });
  test('未读条目跨页同名不能提前选择第一条', () async {
    final events = <String>[];
    final paged = GenchNoticeReader((request) async {
      final step = request['step'] as String;
      events.add(step);
      final more = events.contains('more');
      return switch (step) {
        'home' => {'state': 'opened', 'count': 2},
        'list' => {
          'state': 'list',
          'items': [row, if (more) row],
          'read': false,
          'end': more,
        },
        _ => {'state': step},
      };
    }, pause: () async {});
    await expectLater(
      paged.fetch('0012345', notice),
      throwsA(isA<NoticeProblem>()),
    );
    expect(events, ['home', 'list', 'more', 'list']);
  });
}

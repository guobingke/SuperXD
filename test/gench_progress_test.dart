import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:superxd/page/gench_progress.dart';
import 'package:superxd/theme/campus_palette.dart';
import 'package:superxd/theme/campus_theme.dart';

const _status = '正在等待工作台加载内嵌教务…';

Widget _page(
  int step, {
  bool gradesOnly = false,
  double scale = 1,
  VoidCallback? cancel,
  VoidCallback? showWeb,
  VoidCallback? behind,
}) => MaterialApp(
  theme: campusTheme(palette: CampusPalette.darkValues.first),
  home: Scaffold(
    appBar: AppBar(title: const Text('建桥同步')),
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: Stack(
          key: const ValueKey('web'),
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: behind,
                behavior: HitTestBehavior.opaque,
              ),
            ),
            GenchProgress(
              status: _status,
              step: step,
              gradesOnly: gradesOnly,
              onCancel: cancel ?? () {},
              onShowWeb: showWeb ?? () {},
            ),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('逐步显示建桥同步阶段、进度和状态，等待时不循环重绘', (tester) async {
    const stages = ['工作台', '教务系统', '课表', '成绩', '再次核对'];
    for (final (step, stage) in stages.indexed) {
      await tester.pumpWidget(_page(step));
      await tester.pumpAndSettle();
      expect(find.text(stage), findsOneWidget);
      expect(find.text('第 ${step + 1} 步，共 5 步'), findsOneWidget);
      expect(find.text(_status), findsOneWidget);
    }
    await tester.pumpWidget(_page(2, gradesOnly: true));
    await tester.pumpAndSettle();
    expect(find.text('核对账号'), findsOneWidget);
    expect(find.text('课表'), findsNothing);
  });

  testWidgets('覆盖整个网页，背景不透明，点击空处不穿透', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_page(1, behind: () => taps++));
    final overlay = find.byType(GenchProgress);
    final background = find
        .descendant(of: overlay, matching: find.byType(ColoredBox))
        .first;
    expect(tester.widget<ColoredBox>(background).color.a, 1);
    expect(
      tester.getRect(background),
      tester.getRect(find.byKey(const ValueKey('web'))),
    );
    await tester.tapAt(tester.getTopLeft(overlay) + const Offset(5, 5));
    expect(taps, 0);
  });

  testWidgets('窄屏大字可滚动操作，两个按钮各自只触发一次', (tester) async {
    await tester.binding.setSurfaceSize(const Size(280, 340));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var cancelled = 0;
    var shown = 0;
    await tester.pumpWidget(
      _page(4, scale: 2, cancel: () => cancelled++, showWeb: () => shown++),
    );
    for (final label in ['查看校方网页', '取消同步']) {
      final action = find.text(label);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
    }
    expect(shown, 1);
    expect(cancelled, 1);
    expect(tester.takeException(), isNull);
  });
}

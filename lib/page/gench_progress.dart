import 'package:flutter/material.dart';

import 'package:superxd/theme/campus_icons.dart';
import 'package:superxd/theme/campus_palette.dart';
import 'package:superxd/theme/campus_tokens.dart';

/// 显示校方网页当前执行的步骤，不以等待时间估算完成百分比。
class GenchProgress extends StatelessWidget {
  const GenchProgress({
    super.key,
    required this.status,
    required this.step,
    required this.gradesOnly,
    required this.onCancel,
    required this.onShowWeb,
  });

  final String status;
  final int step;
  final bool gradesOnly;
  final VoidCallback onCancel;
  final VoidCallback onShowWeb;

  static const _stages = [
    ('工作台', CampusIcons.services),
    ('教务系统', CampusIcons.academic),
    ('课表', CampusIcons.todaySelected),
    ('成绩', CampusIcons.grades),
    ('再次核对', CampusIcons.privacy),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = CampusPalette.of(context);
    final index = step.clamp(0, _stages.length - 1);
    final (label, icon) = gradesOnly && index == 2
        ? ('核对账号', CampusIcons.mainAccount)
        : _stages[index];

    return ColoredBox(
      color: palette.surface,
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(CampusGap.section),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor: palette.selectedFill,
                    child: CampusIcon(icon, size: 30, color: palette.primary),
                  ),
                  const SizedBox(height: CampusGap.large),
                  _progress(context, index, label),
                  const SizedBox(height: CampusGap.section),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: CampusGap.medium,
                    runSpacing: CampusGap.tight,
                    children: [
                      TextButton(
                        onPressed: onCancel,
                        child: const Text('取消同步'),
                      ),
                      FilledButton(
                        onPressed: onShowWeb,
                        child: const Text('查看校方网页'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _progress(BuildContext context, int index, String label) {
    final palette = CampusPalette.of(context);
    final type = Theme.of(context).textTheme;
    final count = '第 ${index + 1} 步，共 ${_stages.length} 步';
    return Semantics(
      liveRegion: true,
      excludeSemantics: true,
      label: '$count，$label。$status',
      child: Column(
        children: [
          Text(label, style: type.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: CampusGap.small),
          Text(status, style: type.bodyMedium, textAlign: TextAlign.center),
          const SizedBox(height: CampusGap.section),
          Row(
            children: [
              for (var i = 0; i < _stages.length; i++) ...[
                if (i > 0) const SizedBox(width: CampusGap.tight),
                Expanded(
                  child: Container(
                    height: CampusGap.tight,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(CampusGap.tight),
                      color: i <= index
                          ? palette.accentText
                          : palette.outlineSubtle,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: CampusGap.small),
          Text(count, style: type.bodySmall, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

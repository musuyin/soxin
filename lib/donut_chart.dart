import 'dart:math' as math;

import 'package:flutter/material.dart';

const donutColors = [
  Color(0xff3b887a),
  Color(0xff8a60ba),
  Color(0xffca8548),
  Color(0xff517fbb),
  Color(0xffbb6383),
  Color(0xff82964b),
  Color(0xff4b9bb5),
  Color(0xffba5b57),
  Color(0xff89705e),
  Color(0xffad8d3a),
  Color(0xff6b69a5),
  Color(0xffbb76a4),
];

Color donutColor(int index) => donutColors[index % donutColors.length];

String shareText(num value, num total) =>
    total == 0 ? '—' : '${(100 * value / total).toStringAsFixed(1)}%';

class DonutChart extends StatelessWidget {
  const DonutChart({super.key, required this.values, required this.center});

  final List<num> values;
  final Widget center;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 194),
      child: AspectRatio(
        aspectRatio: 1,
        child: CustomPaint(
          painter: _DonutPainter(
            values,
            Theme.of(context).colorScheme.outlineVariant,
          ),
          child: Center(
            child: FractionallySizedBox(widthFactor: 0.68, child: center),
          ),
        ),
      ),
    ),
  );
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter(this.values, this.track);

  final List<num> values;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.shortestSide * 0.12;
    final ring = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: (size.shortestSide - width) / 2,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final total = values.fold<num>(0, (sum, value) => sum + value);
    canvas.drawOval(ring, paint..color = track);
    if (total == 0) return;
    final multiple = values.where((value) => value > 0).length > 1;
    var start = -math.pi / 2;
    for (final (index, value) in values.indexed) {
      if (value == 0) continue;
      final sweep = 2 * math.pi * (value / total);
      final gap = multiple ? math.min(0.028, sweep * 0.15) : 0.0;
      canvas.drawArc(
        ring,
        start + gap / 2,
        sweep - gap,
        false,
        paint..color = donutColor(index),
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.track != track;
}

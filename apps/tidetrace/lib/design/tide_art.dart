import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'design.dart';

class TideArt extends StatelessWidget {
  const TideArt({super.key, this.theme = 'ocean', this.compact = false});
  final String theme;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final style = context.design;
    final palette = switch (style.style) {
      TideStyle.journal => const [0xFF702E24, 0xFFC96744, 0xFFFFDF96],
      TideStyle.quiet => const [0xFF232C2A, 0xFF555F59, 0xFFDEE8E1],
      TideStyle.orchard => const [0xFF14386C, 0xFF416FC0, 0xFFE1EDF9],
      TideStyle.desk => const [0xFF13334B, 0xFF216A88, 0xFFBBE6E2],
      _ => switch (theme) {
        'life' => const [0xFF6F3D34, 0xFFC57657, 0xFFFFD491],
        'fun' => const [0xFF3E315A, 0xFF8269A7, 0xFFF8D994],
        'open' => const [0xFF2E4640, 0xFF56896B, 0xFFD1E9A3],
        'digital' => const [0xFF354554, 0xFF50748F, 0xFFD4E5F2],
        'tech' => const [0xFF083A54, 0xFF328999, 0xFFF7DEAA],
        'deals' => const [0xFF074458, 0xFF14836D, 0xFFDBF098],
        _ => const [0xFF043D40, 0xFF087F77, 0xFFACEAD6],
      },
    };
    return ExcludeSemantics(
      child: ClipRect(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _Sea(theme, palette.map(Color.new).toList(), compact),
            size: Size.infinite,
          ),
        ),
      ),
    );
  }
}

class _Sea extends CustomPainter {
  const _Sea(this.kind, this.palette, this.compact);
  final String kind;
  final List<Color> palette;
  final bool compact;
  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    final dark = palette[0];
    final mid = palette[1];
    final light = palette[2];
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, height), Offset(width, 0), [
          dark,
          mid,
        ]),
    );
    final anchor = Offset(
      width * (compact ? .65 : .84),
      height * (compact ? .39 : .27),
    );
    final radius = math.min(height * .23, width * (compact ? .21 : .105));
    final shade = Paint()..color = light;
    canvas.drawCircle(anchor, radius, shade);
    final orbit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    for (var ring = 1; ring <= 6; ring++) {
      orbit.color = light.withValues(alpha: .47 - ring * .059);
      canvas.drawCircle(anchor, radius * (1 + ring * .43), orbit);
    }
    for (var count = 0; count < 4; count++) {
      final position =
          anchor +
          Offset.fromDirection(
            math.pi * (.8 + count * .24),
            radius * (1 + (count + 1) * .43),
          );
      canvas.drawCircle(position, compact ? 1 : 1.9, shade);
    }
    final slope = (kind.codeUnits.first % 7) * .021;
    for (var level = 0; level < 4; level++) {
      final high = height * (.34 + .14 * level + slope);
      final line = Path()
        ..moveTo(-1, high + .33 * height)
        ..cubicTo(
          width * .22,
          high - height * .45,
          width * .50,
          high + height * .62,
          width * .76,
          high + .06 * height,
        )
        ..quadraticBezierTo(
          width * .9,
          high - height * .22,
          width + 1,
          high - .055 * height,
        );
      canvas.drawPath(
        Path.from(line)
          ..lineTo(width + 1, height + 1)
          ..lineTo(-1, height + 1)
          ..close(),
        Paint()
          ..color = Color.lerp(
            mid,
            dark,
            .26 + .21 * level,
          )!.withValues(alpha: .84),
      );
      for (var path = 0; path < 7; path++) {
        orbit.color = light.withValues(alpha: .62 / (path + 2));
        orbit.strokeWidth = path == 0 ? 1.25 : .65;
        canvas.drawPath(line.shift(Offset(0, path * height * .019)), orbit);
      }
    }
    if (kind == 'tech') {
      final boat = Path()
        ..moveTo(width * .30, height * .30)
        ..lineTo(width * .30, height * .54)
        ..lineTo(width * .135, height * .54)
        ..close();
      canvas.drawPath(boat, shade);
      canvas.drawPath(
        Path()
          ..moveTo(width * .33, height * .36)
          ..lineTo(width * .41, height * .54)
          ..lineTo(width * .33, height * .54)
          ..close(),
        shade,
      );
    }
    if (!compact) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, height),
            Offset(width * .94, height * .5),
            [dark, dark.withValues(alpha: .72), dark.withValues(alpha: 0)],
            [0, .56, 1],
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_Sea oldDelegate) =>
      kind != oldDelegate.kind ||
      compact != oldDelegate.compact ||
      palette.first != oldDelegate.palette.first;
}

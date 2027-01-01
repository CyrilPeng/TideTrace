import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tidetrace/design/design.dart';

void main() {
  test(
    'all built-in themes preserve contrast and reject poor reading overrides',
    () {
      for (final style in TideStyle.values) {
        for (final mode in Brightness.values) {
          final theme = themeFor(
            style,
            mode,
            overrides: {'text': '#FFFFFF', 'background': '#FFFFFF'},
          );
          final design = theme.extension<TideDesign>()!;
          expect(contrast(design.paper, design.ink), greaterThanOrEqualTo(4.5));
          expect(
            contrast(
              theme.scaffoldBackgroundColor,
              theme.colorScheme.onSurfaceVariant,
            ),
            greaterThanOrEqualTo(4.5),
          );
          expect(design.style, style);
        }
      }
    },
  );
}

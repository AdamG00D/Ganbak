import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/features/chat/widgets/media_widgets.dart';

/// الحجم في سطر عربي كان بيتقلب: «KB 217 • 0%».
void main() {
  double leftOf(TextPainter tp, int i) =>
      tp.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + 1)).first.left;

  test('الرقم قبل الوحدة حتى في سطر عربي', () {
    for (final (bytes, unit) in [(217 * 1024, 'K'), (5 * 1024 * 1024, 'M'), (3 * 1024 * 1024 * 1024, 'G')]) {
      final line = 'وصل 40% من ${formatSize(bytes)}';
      final tp = TextPainter(text: TextSpan(text: line), textDirection: TextDirection.rtl)..layout();
      final digit = line.indexOf(RegExp(r'\d', unicode: true), line.indexOf('من'));
      expect(leftOf(tp, digit), lessThan(leftOf(tp, line.indexOf(unit))), reason: line);
    }
  });

  test('القيم', () {
    String plain(int b) => formatSize(b).replaceAll(RegExp('[\u2066\u2069]'), '');
    expect(plain(217 * 1024), '217 KB');
    expect(plain(1500), '2 KB');
    expect(plain(5 * 1024 * 1024 + 300 * 1024), '5.3 MB');
    expect(plain(3 * 1024 * 1024 * 1024), '3.0 GB');
  });
}

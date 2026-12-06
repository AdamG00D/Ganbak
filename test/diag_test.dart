import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/core/diag.dart';

/// لوجات التجربة: مقفولة في الاختبارات، ومفيش سطر فيها بيطبع محتوى (رسايل، أسماء، باسوردات، أسماء شبكات).
void main() {
  test('مقفولة في الاختبارات', () => expect(Diag.enabled, isFalse));

  test('المعرّفات بتتقص', () {
    expect(Diag.short('0123456789abcdef'), '012345');
    expect(Diag.tail('1733480000000-4-a1b2c3'), 'a1b2c3');
    expect(Diag.short(null), '-');
  });

  test('مفيش لوج بيطبع محتوى', () {
    final banned = RegExp(r'\b(text|name|myName|peerName|pass|password|ssid|body|frame|payload|path|key|seed|pin)\b');
    final calls = RegExp(r"Diag\.log\(([^;]*)\);", dotAll: true);
    var count = 0;
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      for (final m in calls.allMatches(f.readAsStringSync())) {
        count++;
        // أسماء المتغيرات اللي جوه ${...} بس (الكلام الثابت عادي)
        final vars = RegExp(r'\$\{([^}]*)\}|\$([A-Za-z_]\w*)').allMatches(m.group(1)!).map((v) => v.group(1) ?? v.group(2)!);
        for (final v in vars) {
          // اسم قيمة enum (state.name / result.name) مش اسم حد
          final checked = v.replaceAll(RegExp(r'\b(state|result)\.name\b'), '');
          expect(banned.hasMatch(checked), isFalse, reason: '${f.path}: $v');
        }
      }
    }
    expect(count, greaterThan(20));
  });
}

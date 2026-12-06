import 'dart:io';

import 'package:flutter/foundation.dart';

/// لوجات تشخيص للتجربة على الموبايلات (`adb logcat -s flutter`، كل سطر أوله `GANBAK`).
///
/// في نسخ debug / profile بس — نسخة الـ release مبتكتبش أي حاجة. وممنوع فيها أي محتوى: لا رسايل ولا أسماء ولا
/// باسوردات ولا أسماء ملفات؛ أحداث وأرقام ومعرّفات مختصرة ([short]) بس.
class Diag {
  Diag._();

  /// شغال في debug / profile، ومقفول في الـ release وفي `flutter test` (عشان الاختبارات متتملاش كلام).
  static bool enabled = !kReleaseMode && !Platform.environment.containsKey('FLUTTER_TEST');

  static void log(String area, String event) {
    if (!enabled) return;
    debugPrint('GANBAK ${DateTime.now().toIso8601String().substring(11, 23)} $area $event');
  }

  /// أول 6 حروف من معرّف (كفاية نفرّق بين الموبايلات في اللوج).
  static String short(String? id) => id == null ? '-' : (id.length > 6 ? id.substring(0, 6) : id);

  /// آخر 6 حروف (لمعرّفات الرسايل: أولها وقت، وآخرها عشوائي).
  static String tail(String id) => id.length > 6 ? id.substring(id.length - 6) : id;
}

import 'package:flutter/foundation.dart';

import '../features/chat/core/chat_errors.dart';

enum LinkPhase { idle, starting, running, failed }

/// وسيلة ربط الجهاز بالأجهزة اللي حواليه مباشرة (جيرانه في الشبكة).
///
/// • [LanLink]: نفس الواي فاي / الهوت سبوت (UDP للاكتشاف + TCP).
/// • [NearbyLink]: بلوتوث عبر Google Nearby (P2P_CLUSTER).
///
/// الطبقة دي بتنقل "إطارات" نصية بين الجيران بس؛ التوجيه لأبعد من كده
/// (Mesh) في [MeshRouter]، والتشفير فوقهم.
abstract class MeshLink extends ChangeNotifier {
  MeshLink(this.myId);

  /// معرّف الجهاز ده في الشبكة.
  final String myId;

  LinkPhase phase = LinkPhase.idle;

  /// آخر خطأ (يُعرض للمستخدم مع الحل).
  ChatError? error;

  /// أقصى طول لإطار واحد.
  int get maxFrame;

  /// أقصى طول لإطار على وصلة بعينها (الإطار الأكبر بيتقسم في [MeshRouter]).
  int frameLimit(String link) => maxFrame;

  /// أولوية الوصلة لو فيه وصلتين لنفس الجهاز (الأعلى بيكسب — الواي فاي قبل البلوتوث).
  int rank(String link) => 0;

  /// وصلة بطيئة (بلوتوث): الملفات بتبعت أجزاء أقل مرة واحدة عشان "أنا موجود" متستناش وراها.
  bool isSlow(String link) => false;

  /// وصلة ساكتة المدة دي بيقفلها الـ [MeshRouter] (null = الافتراضي بتاعه).
  Duration? silenceLimit(String link) => null;

  bool get supportsVideo;
  bool get supportsCalls;

  /// أقصى حجم لملف في المحادثة الخاصة / في الجروب.
  int get directFileLimit;
  int get groupFileLimit;

  /// سرعة بث ملفات الجروبات (بايت من الملف في الثانية، 0 = من غير حد). البلوتوث بطيء: لو بعتنا أسرع منه الأجزاء
  /// بتتكوّم في الطابور والرسايل و"أنا موجود" بيستنوا وراها دقايق (اتشاف على الموبايلات).
  int get floodRate;

  /// المهلة بعد جزء حجمه [bytes] عشان منعدّيش [rate].
  static Duration paceFor(int bytes, int rate) =>
      rate <= 0 || bytes <= 0 ? Duration.zero : Duration(milliseconds: bytes * 1000 ~/ rate);

  // ---- بيربطهم الـ MeshRouter ----
  void Function(String link)? onUp;
  void Function(String link, String frame)? onFrame;
  void Function(String link)? onDown;

  /// الجهاز ده متوصل بيه بالفعل؟ (عشان منتصلش بيه مرتين)
  bool Function(String nodeId) isLinked = (_) => false;

  /// الوصلة اللي الجهاز ده متوصل بيها دلوقتي (null = مش جار مباشر).
  String? Function(String nodeId) linkOf = (_) => null;

  /// الوصلة دي إحنا اللي بدأناها.
  bool isOutgoing(String link);

  Future<void> start();
  Future<void> stop();
  Future<void> retry();
  Future<void> send(String link, String frame);

  /// قفل وصلة واحدة.
  void drop(String link);

  bool _disposed = false;

  @protected
  void setPhase(LinkPhase p, [ChatError? e]) {
    phase = p;
    error = e;
    notifyListeners();
  }

  void clearError() {
    error = null;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

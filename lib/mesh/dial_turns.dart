import 'dart:math';

/// مين يطلب الوصلة إمتى (بلوتوث): لو الجهازين طلبوا بعض في نفس اللحظة الطلبين بيفشلوا.
///
/// صاحب المعرّف الأصغر بيطلب على طول. الأكبر بيستنى [fallback] + شوية عشوائي من آخر مرة "الدنيا اتغيرت"
/// (شافه لأول مرة، الوصلة وقعت، أو التاني بدأ يطلبه)، وبعدها بيجرب هو كمان. الوقت ده بيتصفّر لما الوصلة
/// تقع — من غيره الاتنين كانوا بيفتكروا إنه دورهم بعد أي انقطاع ويخبطوا في بعض كل مرة بنفس الإيقاع.
class DialTurns {
  DialTurns({Random? rng, this.fallback = const Duration(seconds: 12), this.gap = const Duration(seconds: 8)})
      : _rng = rng ?? Random();

  final Random _rng;

  /// الأكبر بيستنى ده (+ عشوائي) قبل ما يطلب هو.
  final Duration fallback;

  /// أقل وقت بين طلبين لنفس الجهاز (+ عشوائي للأكبر).
  final Duration gap;

  final Map<String, DateTime> _since = {};
  final Map<String, DateTime> _lastTry = {};
  final Map<String, Duration> _jitter = {};

  /// أول مرة نشوف الجهاز ده.
  void seen(String endpoint, DateTime now) {
    if (_since.containsKey(endpoint)) return;
    _restart(endpoint, now);
  }

  /// الوصلة وقعت أو التاني بدأ يطلبنا: الأصغر يبدأ من جديد، والأكبر يستنى تاني.
  /// بس للأجهزة اللي شفناها (طلبات جاية من أي حد متكبّرش الجدول).
  void reset(String endpoint, DateTime now) {
    if (!_since.containsKey(endpoint)) return;
    _restart(endpoint, now);
    _lastTry.remove(endpoint);
  }

  void forget(String endpoint) {
    _since.remove(endpoint);
    _lastTry.remove(endpoint);
    _jitter.remove(endpoint);
  }

  void clear() {
    _since.clear();
    _lastTry.clear();
    _jitter.clear();
  }

  /// أطلب دلوقتي؟ لو آه بيتسجّل إننا جربنا.
  bool tryNow(String endpoint, {required bool iAmSmaller, required DateTime now}) {
    final jitter = iAmSmaller ? Duration.zero : (_jitter[endpoint] ?? Duration.zero);
    if (!iAmSmaller) {
      final since = _since[endpoint] ?? now;
      if (now.difference(since) <= fallback + jitter) return false;
    }
    final last = _lastTry[endpoint];
    if (last != null && now.difference(last) < gap + jitter) return false;
    _lastTry[endpoint] = now;
    return true;
  }

  void _restart(String endpoint, DateTime now) {
    _since[endpoint] = now;
    _jitter[endpoint] = Duration(milliseconds: _rng.nextInt(6000));
  }
}

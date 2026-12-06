import 'dart:math';

/// مين يطلب الوصلة إمتى (بلوتوث): لو الجهازين طلبوا بعض في نفس اللحظة الطلبين بيفشلوا.
///
/// صاحب المعرّف الأصغر بيطلب على طول. الأكبر بيستنى [fallback] + شوية عشوائي من آخر مرة "الدنيا اتغيرت"
/// (شافه لأول مرة، الوصلة وقعت، أو التاني بدأ يطلبه)، وبعدها بيجرب هو كمان. الوقت ده بيتصفّر لما الوصلة
/// تقع — من غيره الاتنين كانوا بيفتكروا إنه دورهم بعد أي انقطاع ويخبطوا في بعض كل مرة بنفس الإيقاع.
///
/// ولو المحاولة فشلت: المحاولات بتتباعد ([backoff]) وبعد [maxFails] مرات بنبطّل لحد ما البلوتوث يلاقيه تاني.
/// محاولة اتصال بموبايل مش موجود بتعطّل البلوتوث لحد دقيقة، والوصلات التانية بتقف معاها (اتشاف على الموبايلات).
///
/// وعشان كده: لو الوصلة وقعت (أو محاولة علّقت وفشلت) الجهاز ده "مشكوك فيه" ([dropped]) — منطلبوش لحد ما البلوتوث
/// يلاقيه تاني ([seen])، أو لحد [suspectFor] (احتياطي). الـ [NearbyLink] بيعيد البحث عشان يعرف بسرعة لو لسه موجود.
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
  final Map<String, int> _fails = {};
  final Map<String, DateTime> _notBefore = {};
  final Map<String, DateTime> _suspect = {};

  /// أقصى مدة بنستنى فيها إن البلوتوث يلاقي الجهاز المشكوك فيه تاني قبل ما نرجع نحاول عادي.
  static const suspectFor = Duration(seconds: 120);

  /// المهلة بعد كل محاولة فاشلة (الأولى، التانية، التالتة وبعدها).
  static const backoff = [Duration(seconds: 30), Duration(seconds: 60), Duration(seconds: 120)];
  static const maxFails = 3;

  /// البلوتوث لقى الجهاز ده (أول مرة، أو تاني): لو كنا بطّلنا نحاول، نرجع نحاول.
  void seen(String endpoint, DateTime now) {
    _suspect.remove(endpoint);
    if (_fails.remove(endpoint) != null) _notBefore.remove(endpoint);
    if (_since.containsKey(endpoint)) return;
    _restart(endpoint, now);
  }

  /// المحاولة فشلت.
  void failed(String endpoint, DateTime now) {
    if (!_since.containsKey(endpoint)) return;
    final n = (_fails[endpoint] ?? 0) + 1;
    _fails[endpoint] = n;
    _notBefore[endpoint] = now.add(backoff[(n - 1).clamp(0, backoff.length - 1)]);
  }

  /// اتوصلنا: ننسى الفشل اللي فات.
  void connected(String endpoint) {
    _fails.remove(endpoint);
    _notBefore.remove(endpoint);
    _suspect.remove(endpoint);
  }

  /// الوصلة وقعت أو محاولة علّقت وفشلت: يمكن الجهاز مشي. منطلبوش لحد ما يتلاقى تاني.
  void dropped(String endpoint, DateTime now) {
    if (_since.containsKey(endpoint)) _suspect[endpoint] = now;
  }

  /// مشكوك فيه دلوقتي؟
  bool suspect(String endpoint, DateTime now) {
    final at = _suspect[endpoint];
    if (at == null) return false;
    if (now.difference(at) < suspectFor) return true;
    _suspect.remove(endpoint);
    return false;
  }

  /// فيه جهاز مشكوك فيه بقاله [atLeast] على الأقل؟ (عشان نعيد البحث)
  bool anySuspect(DateTime now, {Duration atLeast = Duration.zero}) {
    _suspect.removeWhere((_, at) => now.difference(at) >= suspectFor);
    return _suspect.values.any((at) => now.difference(at) >= atLeast);
  }

  /// بطّلنا نحاول (لحد ما يتلاقى تاني).
  bool parked(String endpoint) => (_fails[endpoint] ?? 0) >= maxFails;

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
    _fails.remove(endpoint);
    _notBefore.remove(endpoint);
    _suspect.remove(endpoint);
  }

  void clear() {
    _since.clear();
    _lastTry.clear();
    _jitter.clear();
    _fails.clear();
    _notBefore.clear();
    _suspect.clear();
  }

  /// أطلب دلوقتي؟ لو آه بيتسجّل إننا جربنا.
  bool tryNow(String endpoint, {required bool iAmSmaller, required DateTime now}) {
    if (parked(endpoint) || suspect(endpoint, now)) return false;
    final wait = _notBefore[endpoint];
    if (wait != null && now.isBefore(wait)) return false;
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

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/mesh/dial_turns.dart';

/// مين يطلب وصلة البلوتوث إمتى — خصوصًا بعد ما الوصلة تقع (الجهازين كانوا بيطلبوا بعض في نفس اللحظة للأبد).
void main() {
  final t0 = DateTime(2026, 12, 6, 12);
  DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

  test('أول مرة: الأصغر يطلب على طول، والأكبر يستنى', () {
    final small = DialTurns(rng: Random(1))..seen('e', t0);
    final big = DialTurns(rng: Random(2))..seen('e', t0);
    expect(small.tryNow('e', iAmSmaller: true, now: t0), isTrue);
    expect(big.tryNow('e', iAmSmaller: false, now: at(5)), isFalse);
    expect(big.tryNow('e', iAmSmaller: false, now: at(12)), isFalse);
    expect(big.tryNow('e', iAmSmaller: false, now: at(19)), isTrue); // 12 ث + لحد 6 ث عشوائي
  });

  test('بعد ما الوصلة تقع: الأكبر يرجع يستنى، والأصغر يطلب على طول', () {
    final small = DialTurns(rng: Random(1))..seen('e', t0);
    final big = DialTurns(rng: Random(2))..seen('e', t0);
    expect(small.tryNow('e', iAmSmaller: true, now: t0), isTrue);
    // الوصلة فضلت شغالة دقيقة ووقعت
    small.reset('e', at(60));
    big.reset('e', at(60));
    expect(small.tryNow('e', iAmSmaller: true, now: at(61)), isTrue);
    for (var s = 60; s <= 72; s += 4) {
      expect(big.tryNow('e', iAmSmaller: false, now: at(s)), isFalse, reason: 'الثانية $s');
    }
  });

  test('من غير reset (اللي كان بيحصل): الاتنين بيطلبوا في نفس اللحظة', () {
    // التصليح بيعتمد على reset — ده بيوضح المشكلة القديمة
    final big = DialTurns(rng: Random(2))..seen('e', t0);
    expect(big.tryNow('e', iAmSmaller: false, now: at(61)), isTrue);
  });

  test('التاني بيطلبنا: الأكبر يأجّل دوره', () {
    final big = DialTurns(rng: Random(2))..seen('e', t0);
    big.reset('e', at(15)); // الأصغر بدأ يطلب
    expect(big.tryNow('e', iAmSmaller: false, now: at(20)), isFalse);
    expect(big.tryNow('e', iAmSmaller: false, now: at(34)), isTrue);
  });

  test('المحاولات بينها فاصل، والأكبر فاصله فيه عشوائي', () {
    final small = DialTurns(rng: Random(1))..seen('e', t0);
    expect(small.tryNow('e', iAmSmaller: true, now: t0), isTrue);
    expect(small.tryNow('e', iAmSmaller: true, now: at(4)), isFalse);
    expect(small.tryNow('e', iAmSmaller: true, now: at(8)), isTrue);

    final waits = <int>{};
    for (var seed = 0; seed < 20; seed++) {
      final big = DialTurns(rng: Random(seed))..seen('e', t0);
      var s = 0;
      while (!big.tryNow('e', iAmSmaller: false, now: t0.add(Duration(milliseconds: s)))) {
        s += 100;
      }
      expect(s, inInclusiveRange(12000, 18100));
      waits.add(s);
    }
    expect(waits.length, greaterThan(5)); // مش كلهم نفس الإيقاع
  });

  test('reset لجهاز مشفناهوش ميضيفوش للجدول، وforget بتنسى', () {
    final turns = DialTurns(rng: Random(1));
    turns.reset('ghost', t0); // طلب جاي من جهاز مش في القايمة
    turns.seen('ghost', at(50)); // لو reset كانت ضافته، كان العد بدأ من t0
    expect(turns.tryNow('ghost', iAmSmaller: false, now: at(55)), isFalse);
    turns.seen('e', t0);
    turns.forget('e');
    turns.seen('e', at(100));
    expect(turns.tryNow('e', iAmSmaller: false, now: at(105)), isFalse);
  });

  // على الموبايلات: محاولة اتصال بموبايل مشي بتعطّل البلوتوث لحد دقيقة، والوصلات التانية بتقف معاها
  test('المحاولة الفاشلة: 30 ثم 60 ثم 120 ثانية، وبعد 3 مرات بنبطّل لحد ما يتلاقى تاني', () {
    final t = DialTurns(rng: Random(1))..seen('e', t0);
    expect(t.tryNow('e', iAmSmaller: true, now: t0), isTrue);
    t.failed('e', at(1));
    expect(t.tryNow('e', iAmSmaller: true, now: at(20)), isFalse);
    expect(t.tryNow('e', iAmSmaller: true, now: at(32)), isTrue);
    t.failed('e', at(40));
    expect(t.tryNow('e', iAmSmaller: true, now: at(90)), isFalse);
    expect(t.tryNow('e', iAmSmaller: true, now: at(101)), isTrue);
    t.failed('e', at(110));
    expect(t.parked('e'), isTrue);
    expect(t.tryNow('e', iAmSmaller: true, now: at(1000)), isFalse);
    // البلوتوث لقاه تاني: نرجع نحاول
    t.seen('e', at(1001));
    expect(t.parked('e'), isFalse);
    expect(t.tryNow('e', iAmSmaller: true, now: at(1001)), isTrue);
  });

  test('اتوصلنا: الفشل اللي فات بيتنسي', () {
    final t = DialTurns(rng: Random(1))..seen('e', t0);
    t.failed('e', t0);
    t.failed('e', at(31));
    t.connected('e');
    t.reset('e', at(100)); // الوصلة وقعت بعدها
    expect(t.tryNow('e', iAmSmaller: true, now: at(100)), isTrue);
  });

  test('فشل لجهاز مش في القايمة ميتسجلش', () {
    final t = DialTurns(rng: Random(1));
    t.failed('ghost', t0);
    t.seen('ghost', at(1));
    expect(t.tryNow('ghost', iAmSmaller: true, now: at(1)), isTrue);
  });

  test('الوصلة وقعت: منطلبوش لحد ما البلوتوث يلاقيه تاني (طلب لجهاز مشي بيعلّق البلوتوث دقيقة)', () {
    final t = DialTurns(rng: Random(1));
    final t0 = DateTime(2026);
    t.seen('e', t0);
    expect(t.tryNow('e', iAmSmaller: true, now: t0), isTrue);
    final drop = t0.add(const Duration(minutes: 1));
    t.reset('e', drop);
    t.dropped('e', drop);
    expect(t.suspect('e', drop), isTrue);
    expect(t.tryNow('e', iAmSmaller: true, now: drop.add(const Duration(seconds: 30))), isFalse);
    expect(t.anySuspect(drop.add(const Duration(seconds: 2)), atLeast: const Duration(seconds: 5)), isFalse);
    expect(t.anySuspect(drop.add(const Duration(seconds: 6)), atLeast: const Duration(seconds: 5)), isTrue);
    // البحث لقاه تاني: نطلبه على طول
    final again = drop.add(const Duration(seconds: 20));
    t.seen('e', again);
    expect(t.suspect('e', again), isFalse);
    expect(t.tryNow('e', iAmSmaller: true, now: again), isTrue);
  });

  test('مشكوك فيه ومتلاقاش: بعد suspectFor نرجع نحاول عادي، واتوصلنا بيلغي الشك', () {
    final t = DialTurns(rng: Random(1));
    final t0 = DateTime(2026);
    t.seen('e', t0);
    t.dropped('e', t0);
    expect(t.tryNow('e', iAmSmaller: true, now: t0.add(const Duration(seconds: 119))), isFalse);
    expect(t.tryNow('e', iAmSmaller: true, now: t0.add(DialTurns.suspectFor)), isTrue);
    expect(t.anySuspect(t0.add(DialTurns.suspectFor)), isFalse);
    t.dropped('e', t0);
    t.connected('e');
    expect(t.suspect('e', t0), isFalse);
    // جهاز مش في القايمة ميتسجلش
    t.dropped('x', t0);
    expect(t.anySuspect(t0), isFalse);
  });
}

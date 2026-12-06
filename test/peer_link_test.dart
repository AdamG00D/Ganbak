import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/core/crypto/kdf.dart';
import 'package:ganbak/core/profile/profile.dart';
import 'package:ganbak/features/chat/core/chat_session.dart';
import 'package:ganbak/mesh/peer_link.dart';

/// على الموبايلات: بعد ملف جروب كبير على البلوتوث، محاولات الاتصال القديمة اتكوّمت في الطابور ووصلت مرة واحدة،
/// والشات الخاص دخل دوامة (~10 مرات قفل في الثانية) مبتقفش.
void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('ganbak_peer_'));
  tearDown(() async => tmp.delete(recursive: true));

  Future<(PeerLink, PeerLink, List<(bool, String)>)> pair() async {
    final pa = await Profile.fromSeed(Kdf.randomBytes(32), name: 'a', color: 1);
    final pb = await Profile.fromSeed(Kdf.randomBytes(32), name: 'b', color: 2);
    final wire = <(bool toB, String body)>[];
    ChatSession session(Profile me, Profile peer) => ChatSession(
          myName: me.name,
          identity: me.keyPair,
          myStaticKey: me.publicKey,
          expectedPeerKey: peer.publicKey,
          mediaRoot: tmp,
        );
    final a = PeerLink(
      myId: pa.id,
      peerId: pb.id,
      session: session(pa, pb),
      send: (body) async => wire.add((true, body)),
      maxFrame: () => 30000,
      incomingWindow: const Duration(milliseconds: 500),
    );
    final b = PeerLink(
      myId: pb.id,
      peerId: pa.id,
      session: session(pb, pa),
      send: (body) async => wire.add((false, body)),
      maxFrame: () => 30000,
      incomingWindow: const Duration(milliseconds: 500),
    );
    return (a, b, wire);
  }

  /// يوصّل اللي على السلك بالترتيب. يرجّع عدد الإطارات، أو -1 لو مبيهداش (دوامة).
  Future<int> pump(PeerLink a, PeerLink b, List<(bool, String)> wire, {int cap = 400}) async {
    var n = 0;
    // "هدي" = مفيش إطارات جديدة 300 ms (التشفير بياخد وقت حقيقي)
    var quiet = 0;
    while (quiet < 6) {
      if (wire.isEmpty) {
        quiet++;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        continue;
      }
      quiet = 0;
      if (++n > cap) return -1;
      final (toB, body) = wire.removeAt(0);
      (toB ? b : a).onFrame(body);
      await pumpEventQueue(times: 20);
    }
    return n;
  }

  /// محاولات اتصال قديمة كل واحدة برقم جلسة جديد، محدش استلمها (واقفة في الطابور).
  Future<void> stale(PeerLink p, int count) async {
    for (var i = 0; i < count; i++) {
      p.dial();
      await pumpEventQueue(times: 20);
      await p.session.detach(sayBye: false);
    }
  }

  test('محاولات قديمة متكوّمة من الناحيتين: مفيش دوامة، والاتنين يتوصلوا', () async {
    final (a, b, wire) = await pair();
    await stale(a, 5);
    await stale(b, 5);
    a.dial();
    b.dial();
    var total = 0;
    for (var round = 0; round < 3; round++) {
      final frames = await pump(a, b, wire);
      expect(frames, isNot(-1), reason: 'الطرفين فضلوا يفتحوا جلسات على أرقام قديمة (دوامة)');
      total += frames;
      if (a.session.state == SessionState.ready && b.session.state == SessionState.ready) break;
      // زي التطبيق: جلسة مستنية رد مش جاي بتقفل بعد مهلة، والـ hub بيحاول تاني برقم جديد
      await Future<void>.delayed(const Duration(milliseconds: 600));
      for (final p in [a, b]) {
        if (p.session.state != SessionState.ready) {
          await p.session.detach(sayBye: false);
          p.dial();
        }
      }
    }
    expect(total, lessThan(200));
    expect(a.session.state, SessionState.ready);
    expect(b.session.state, SessionState.ready);
    await a.session.detach(sayBye: false);
    await b.session.detach(sayBye: false);
  });

  test('الاتنين بيتصلوا في نفس اللحظة والـ hello بتوصل والمفتاح لسه بيتولّد: بيتوصلوا', () async {
    for (final smallerWaits in [true, false]) {
      final (a, b, wire) = await pair();
      final aSmaller = a.myId.compareTo(a.peerId) < 0;
      // "late" بدأ والـ hello بتاعه لسه مطلعتش؛ "early" الـ hello بتاعه على السلك
      final (early, late, lateIsA) = (aSmaller == smallerWaits) ? (b, a, true) : (a, b, false);
      early.dial();
      for (var i = 0; i < 100 && wire.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      final hello = wire.removeAt(0).$2;
      late.dial();
      expect(late.session.state, isNot(SessionState.securing), reason: 'المفتاح لسه بيتولّد');
      late.onFrame(hello);
      expect(await pump(a, b, wire), isNot(-1));
      expect(a.session.state, SessionState.ready, reason: 'lateIsA=$lateIsA smallerWaits=$smallerWaits');
      expect(b.session.state, SessionState.ready, reason: 'lateIsA=$lateIsA smallerWaits=$smallerWaits');
      await a.session.detach(sayBye: false);
      await b.session.detach(sayBye: false);
    }
  });

  test('إطار على رقم جلسة خلصت بيترمي، حتى لو hello', () async {
    final (a, b, wire) = await pair();
    a.dial();
    expect(await pump(a, b, wire), greaterThan(0));
    expect(a.session.state, SessionState.ready);
    // رد قديم على الجلسة دي بعد ما b بدأ جلسة جديدة: a يقبل الجديدة بس
    await b.session.detach(sayBye: false);
    wire.clear();
    b.dial();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final fresh = wire.firstWhere((w) => !w.$1 && PeerLink.isHello(w.$2)).$2;
    expect(a.onFrame(fresh), isTrue);
    final oldSid = fresh.substring(0, fresh.indexOf('|'));
    expect(a.onFrame(fresh), isFalse, reason: 'نفس الجلسة: مش جديدة');
    // hello مزوّر بنفس رقم جلسة a الأولى (اتبدلت) — بيترمي
    await a.session.detach(sayBye: false);
    a.dial();
    expect(a.onFrame('$oldSid|{"t":"hello"}'), isFalse);
    wire.clear();
    await a.session.detach(sayBye: false);
    await b.session.detach(sayBye: false);
  });

  test('سيل hello بأرقام جديدة: بحد أقصى 4 جلسات جديدة كل 10 ثواني', () async {
    final (a, _, wire) = await pair();
    var accepted = 0;
    for (var i = 0; i < 20; i++) {
      if (a.onFrame('${Kdf.hex(Kdf.randomBytes(4))}|{"t":"hello","v":1}')) accepted++;
      await pumpEventQueue(times: 5);
    }
    expect(accepted, 4);
    wire.clear();
    await a.session.detach(sayBye: false);
  });
}

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/core/crypto/kdf.dart';
import 'package:ganbak/core/profile/profile.dart';
import 'package:ganbak/features/net/wasl_network.dart';
import 'package:ganbak/mesh/mesh_router.dart';

import 'support.dart';

/// "شبكة جنبك": عرض الشبكة بيوصل مع "أنا موجود"، واللي بيظهر للمستخدم هو اللي جنبه بس.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('العرض في الإعلان', () {
    test('بيتقري صح، والقيم الغلط بتترمي', () {
      expect(WifiOffer.fromWire({'s': 'DIRECT-ab-Wasl', 'p': 'abcd1234', 'x': 1})?.ssid, 'DIRECT-ab-Wasl');
      expect(WifiOffer.fromWire({'s': 'AndroidShare_1', 'p': 'abcd1234', 'x': 3})?.security, 3);
      expect(WifiOffer.fromWire({'s': 'open', 'p': '', 'x': 0})?.pass, '');
      expect(WifiOffer.fromWire({'s': '', 'p': 'abcd1234'}), isNull);
      expect(WifiOffer.fromWire({'s': 'x' * 33, 'p': 'abcd1234'}), isNull);
      expect(WifiOffer.fromWire({'s': 'net', 'p': 'short'}), isNull, reason: 'WPA محتاج 8 حروف على الأقل');
      expect(WifiOffer.fromWire({'s': 'net', 'p': 'p' * 64}), isNull);
      expect(WifiOffer.fromWire({'s': 'bad\u0000name', 'p': 'abcd1234'}), isNull);
      expect(WifiOffer.fromWire('nope'), isNull);
      expect(WifiOffer.fromWire({'s': 'net', 'p': 'abcd1234', 'x': 9})?.security, 1, reason: 'نوع غريب = WPA2');
    });

    test('الشبكة بتوصل للجيران مع "أنا موجود" وبتختفي لما تتقفل', () async {
      final net = MemoryNet();
      final routers = <MeshRouter>[];
      WifiOffer? offer;
      Future<(Profile, MeshRouter)> dev(String name, {bool host = false}) async {
        final p = await Profile.fromSeed(Kdf.randomBytes(32), name: name, color: 1);
        final r = MeshRouter(
          link: net.add(p.id),
          presenceEvery: const Duration(milliseconds: 100),
          nodeTtl: const Duration(seconds: 5),
          describe: () => {
            'n': p.name,
            'c': p.color,
            'k': base64.encode(p.publicKey),
            's': base64.encode(p.signKey),
            if (host) 'w': ?offer?.toWire(),
          },
          sign: p.sign,
        );
        routers.add(r);
        await r.start();
        return (p, r);
      }

      final (ha, ra) = await dev('أحمد', host: true);
      final (hb, rb) = await dev('بسمة');
      final (_, rc) = await dev('كريم');
      net.connect(ha.id, hb.id);
      net.connect(hb.id, rc.myId);
      await waitFor(() => rb.nodes.containsKey(ha.id) && rc.nodes.containsKey(ha.id));
      expect(rb.nodes[ha.id]!.wifi, isNull);

      offer = const WifiOffer(ssid: 'AndroidShare_4821', pass: 'k3v9x2m8q1');
      ra.announce();
      await waitFor(() => rb.nodes[ha.id]!.wifi != null && rc.nodes[ha.id]!.wifi != null);
      expect(rb.nodes[ha.id]!.wifi, offer);
      // بسمة جنبه (جار مباشر) فتشوف العرض، كريم بعيد (عن طريق بسمة) فلأ
      expect(WaslNetwork.offersAmong(rb.nodes.values, state: NetState.idle).map((n) => n.id), [ha.id]);
      expect(WaslNetwork.offersAmong(rc.nodes.values, state: NetState.idle), isEmpty);

      offer = null;
      ra.announce();
      await waitFor(() => rb.nodes[ha.id]!.wifi == null);
      for (final r in routers) {
        await r.stop();
        r.dispose();
      }
    });
  });

  group('مين يشوف العرض', () {
    MeshNode node(String id, {WifiOffer? wifi, int hops = 1}) => MeshNode(id, Uint8List(32))
      ..name = id
      ..wifi = wifi
      ..hops = hops;
    const a = WifiOffer(ssid: 'net-a', pass: 'abcd1234');
    const b = WifiOffer(ssid: 'net-b', pass: 'abcd1234');

    test('الجيران المباشرين بس، ومش الشبكة اللي أنا فيها ولا اللي قلت عليها مش دلوقتي', () {
      final nodes = [
        node('aaaaaaaaaaaaaaa1', wifi: a),
        node('aaaaaaaaaaaaaaa2', wifi: b),
        node('aaaaaaaaaaaaaaa3', wifi: a, hops: 2),
        node('aaaaaaaaaaaaaaa4'),
      ];
      expect(WaslNetwork.offersAmong(nodes, state: NetState.idle).length, 2);
      expect(WaslNetwork.offersAmong(nodes, state: NetState.joined, joined: a).single.wifi, b);
      expect(WaslNetwork.offersAmong(nodes, state: NetState.idle, dismissed: {'net-b'}).single.wifi, a);
      // وأنا فاتح شبكة أو بدخل واحدة: مفيش عروض
      expect(WaslNetwork.offersAmong(nodes, state: NetState.hosting), isEmpty);
      expect(WaslNetwork.offersAmong(nodes, state: NetState.joining), isEmpty);
    });
  });

  group('الاستغاثة', () {
    test('بتتقري صح: النص بيتقص وحروف التحكم بتتشال', () {
      expect(SosSignal.fromWire({'t': 'عند البوابة'})?.text, 'عند البوابة');
      expect(SosSignal.fromWire({'t': 'x' * 500})?.text.length, SosSignal.maxLength);
      expect(SosSignal.fromWire({'t': 'a\u0000b'})?.text, 'a b');
      expect(SosSignal.fromWire({'t': 5})?.text, '', reason: 'من غير نص = استغاثة برضه');
      expect(SosSignal.fromWire('x'), isNull);
      expect(SosSignal.fromWire(null), isNull);
    });

    test('بتوصل للبعيد عن طريق اللي في النص وبتختفي لما تقف', () async {
      final net = MemoryNet();
      final routers = <MeshRouter>[];
      SosSignal? sos;
      Future<(Profile, MeshRouter)> dev(String name, {bool caller = false}) async {
        final p = await Profile.fromSeed(Kdf.randomBytes(32), name: name, color: 1);
        final r = MeshRouter(
          link: net.add(p.id),
          presenceEvery: const Duration(milliseconds: 100),
          nodeTtl: const Duration(seconds: 5),
          describe: () => {
            'n': p.name,
            'c': p.color,
            'k': base64.encode(p.publicKey),
            's': base64.encode(p.signKey),
            if (caller) 'sos': ?sos?.toWire(),
          },
          sign: p.sign,
        );
        routers.add(r);
        await r.start();
        return (p, r);
      }

      final (pa, ra) = await dev('أحمد', caller: true);
      final (pb, _) = await dev('بسمة');
      final (pc, rc) = await dev('كريم');
      net.connect(pa.id, pb.id);
      net.connect(pb.id, pc.id);
      await waitFor(() => rc.nodes.containsKey(pa.id));
      expect(rc.nodes[pa.id]!.sos, isNull);
      sos = const SosSignal('عند البوابة');
      ra.announce();
      await waitFor(() => rc.nodes[pa.id]!.sos != null);
      expect(rc.nodes[pa.id]!.sos!.text, 'عند البوابة');
      expect(rc.nodes[pa.id]!.hops, 2);
      sos = null;
      ra.announce();
      await waitFor(() => rc.nodes[pa.id]!.sos == null);
      for (final r in routers) {
        await r.stop();
        r.dispose();
      }
    });
  });

  group('كود الشبكة والاقتراح', () {
    test('نص الـ QR بيتعمل صح والحروف الخاصة بتتهرّب', () {
      expect(const WifiOffer(ssid: 'AndroidShare_4821', pass: 'k3v9x2m8q1').qrText,
          'WIFI:T:WPA;S:AndroidShare_4821;P:k3v9x2m8q1;;');
      expect(const WifiOffer(ssid: 'a;b', pass: r'p:a\ss,"1', security: 2).qrText, r'WIFI:T:SAE;S:a\;b;P:p\:a\\ss\,\"1;;');
      expect(const WifiOffer(ssid: 'open', pass: '', security: 0).qrText, 'WIFI:T:nopass;S:open;;');
    });

    test('الاقتراح بيظهر لواحد بس: أصغر معرّف، و3 على الأقل على البلوتوث، ومفيش شبكة', () {
      const ids = ['22', '33', '44'];
      bool s(String me, {List<String> bt = ids, bool offer = false, NetState st = NetState.idle, bool dis = false}) =>
          WaslNetwork.suggestAmong(myId: me, bluetoothNeighbours: bt, anyOffer: offer, state: st, dismissed: dis);
      expect(s('11'), isTrue);
      expect(s('23'), isFalse, reason: 'فيه حد معرّفه أصغر');
      expect(s('11', bt: ['22', '33']), isFalse, reason: 'أقل من 3');
      expect(s('11', offer: true), isFalse, reason: 'فيه شبكة مفتوحة');
      expect(s('11', st: NetState.joined), isFalse);
      expect(s('11', dis: true), isFalse);
    });
  });

  // على التابلت: الشبكة وقعت، وطلبها فضل متسجّل في النظام فالواي فاي مرجعش للشبكة العادية
  group('الخروج من الشبكة', () {
    const channel = MethodChannel('wasl/net');
    final calls = <String>[];
    final net = WaslNetwork.instance;

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c.method);
        return switch (c.method) {
          'join' => true,
          'hostStart' => {'ssid': 'DIRECT-ab', 'pass': 'abcd1234', 'sec': 1},
          'hostActive' => true,
          _ => null,
        };
      });
    });
    tearDown(() async {
      await net.shutdown();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    test('بعد ما الشبكة تقع، الخروج لسه بيكلّم النظام', () async {
      final offer = MeshNode('aaaaaaaaaaaaaaa1', Uint8List(32))
        ..name = 'a'
        ..wifi = const WifiOffer(ssid: 'net-a', pass: 'abcd1234')
        ..hops = 1;
      expect(await net.join(offer), isNull);
      expect(net.state, NetState.joined);
      net.onSystemEvent('netLost');
      expect(net.state, NetState.idle);
      calls.clear();
      await net.leave();
      expect(calls, ['leave']);
    });

    test('الخروج ميقفلش شبكة أنا فاتحها', () async {
      expect(await net.host(), isNull);
      expect(net.state, NetState.hosting);
      calls.clear();
      await net.leave();
      expect(net.state, NetState.hosting);
      expect(calls, isNot(contains('leave')));
    });
  });
}

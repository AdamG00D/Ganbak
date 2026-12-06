import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/core/crypto/kdf.dart';
import 'package:ganbak/core/profile/profile.dart';
import 'package:ganbak/features/chat/core/chat_session.dart';
import 'package:ganbak/features/groups/group.dart';
import 'package:ganbak/features/groups/group_session.dart';
import 'package:ganbak/mesh/mesh_link.dart';
import 'package:ganbak/mesh/mesh_router.dart';

import 'support.dart';

/// ملفات الجروبات على البلوتوث بتتبعت بسرعة الوصلة الحقيقية (مش أسرع منها بعشر مرات).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('المهلة على قد حجم الجزء والسرعة', () {
    expect(MeshLink.paceFor(24 * 1024, 24 * 1024), const Duration(seconds: 1));
    expect(MeshLink.paceFor(16575, 24 * 1024).inMilliseconds, inInclusiveRange(650, 700));
    expect(MeshLink.paceFor(16575, 0), Duration.zero); // واي فاي: من غير حد
    expect(MeshLink.paceFor(0, 24 * 1024), Duration.zero);
  });

  test('الموجّه بيعرف لو فيه جار على وصلة بطيئة', () async {
    final net = MemoryNet();
    final people = [
      await Profile.fromSeed(Kdf.randomBytes(32), name: 'أحمد', color: 1),
      await Profile.fromSeed(Kdf.randomBytes(32), name: 'بسمة', color: 2),
    ];
    final ids = [for (final p in people) p.id];
    final routers = [
      for (final p in people)
        MeshRouter(
          link: net.add(p.id),
          presenceEvery: const Duration(milliseconds: 100),
          describe: () => {'n': p.name, 'c': p.color, 'k': base64.encode(p.publicKey), 's': base64.encode(p.signKey)},
          sign: p.sign,
        ),
    ];
    for (final r in routers) {
      await r.start();
    }
    expect(routers[0].hasSlowLink, isFalse);
    net.connect(ids[0], ids[1]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(routers[0].hasSlowLink, isFalse);
    net.links[ids[0]]!.slow = true;
    expect(routers[0].hasSlowLink, isTrue);
    for (final r in routers) {
      await r.stop();
    }
  });

  test('الجروب بيستنى بعد كل جزء على قد حجمه', () async {
    final tmp = await Directory.systemTemp.createTemp('wasl_pacing');
    addTearDown(() => tmp.delete(recursive: true));
    final p = await Profile.fromSeed(Kdf.randomBytes(32), name: 'أحمد', color: 1);
    final info = await GroupInfo.create(name: 'الشلة', mode: GroupMode.open, owner: p.id);
    final asked = <int>[];
    final s = GroupSession(
      groupId: info.id,
      groupKey: info.key,
      myId: p.id,
      myName: p.name,
      transmit: (_) async {},
      online: () => true,
      chunkSize: 4096,
      pacing: (bytes) {
        asked.add(bytes);
        return const Duration(milliseconds: 1);
      },
      allowVideo: false,
      maxFileBytes: 1024 * 1024,
      mediaRoot: tmp,
      sign: p.sign,
      myBoxKey: base64.encode(p.publicKey),
      mySignKey: base64.encode(p.signKey),
    );
    final file = File('${tmp.path}/f.bin')..writeAsBytesSync(List.filled(4096 * 2 + 100, 7));
    expect(await s.sendMedia(file, MediaKind.file, name: 'f.bin'), isNull);
    for (var i = 0; i < 50 && asked.length < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(asked, [4096, 4096, 100]);
  });
}

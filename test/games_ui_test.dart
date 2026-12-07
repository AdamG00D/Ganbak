import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/core/theme/app_theme.dart';
import 'package:ganbak/features/games/core/game_kind.dart';
import 'package:ganbak/features/games/core/game_room.dart';
import 'package:ganbak/features/games/engines/engines.dart';
import 'package:ganbak/features/games/ui/game_card.dart';
import 'package:ganbak/features/games/ui/game_help.dart';
import 'package:ganbak/features/games/ui/game_screen.dart';
import 'package:ganbak/l10n/l10n.dart';
import 'package:ganbak/widgets/identity.dart';

class _Link implements RoomLink {
  @override
  String get myId => 'aaaaaaaaaaaaaaa1';
  @override
  String get myName => 'زياد';
  @override
  bool get trustedPublic => true;
  @override
  void sendAll(Map<String, dynamic> m) {}
  @override
  void sendTo(String id, Map<String, dynamic> m) {}
  @override
  void changed(GameRoom room) {}
}

Widget _app(Widget home, {Locale locale = const Locale('ar')}) => MaterialApp(
      theme: AppTheme.build(AccentTheme.all.first, Brightness.light),
      locale: locale,
      supportedLocales: L10n.supported,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
    );

/// شاشات الألعاب: بتترسم بحالة حقيقية، ومبتقعش لو صاحب الغرفة بعت حاجات غريبة.
void main() {
  const me = 'aaaaaaaaaaaaaaa1';
  final others = ['aaaaaaaaaaaaaaa2', 'aaaaaaaaaaaaaaa3', 'aaaaaaaaaaaaaaa4', 'aaaaaaaaaaaaaaa5', 'aaaaaaaaaaaaaaa6'];

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  for (final kind in GameKind.values) {
    testWidgets('${kind.id}: حالة حقيقية من القواعد', (tester) async {
      phone(tester);
      final players = [me, ...others.take(kind.minPlayers - 1)];
      final room = GameRoom(id: '00112233aabb', kind: kind, host: me, link: _Link(), engineFactory: createEngine)
        ..players = players;
      for (final p in players) {
        room.names[p] = p.substring(14);
      }
      room.start();
      await tester.pumpWidget(_app(GameScreen(room: room)));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      room.close(RoomEnd.ended);
      await tester.pump();
    });

    testWidgets('${kind.id}: حالة غريبة مبتوقعش الشاشة', (tester) async {
      phone(tester);
      final room = GameRoom(id: '00112233aabb', kind: kind, host: 'aaaaaaaaaaaaaaa2', link: _Link())
        ..players = [me, 'aaaaaaaaaaaaaaa2']
        ..phase = RoomPhase.playing;
      for (final junk in <Map<String, dynamic>>[
        {'o': 5, 'turn': 7, 'phase': 3, 's': [1], 'roles': 'x', 'ready': 'y', 'hist': [1, 'a'], 'opts': {'a': 1}},
        {'phase': 'vote', 'voted': [1, 2], 'alive': 'all', 'left': 'soon', 'votes': [], 'picks': 'x', 'right': 'r'},
        {'phase': 'done', 'spy': 3, 'word': 9, 'options': [1], 'caught': [], 'side': 1, 'out': 5, 'died': {}},
        {'phase': 'fire', 'shots': {'x': 'y'}, 'revealed': {'a': 1}, 'pending': 'p', 'cheat': 4},
      ]) {
        room.view = junk;
        room.secret = {'role': 5, 'team': 'x', 'kills': [1], 'checks': [[1], 'x'], 'word': 3, 'spy': 'yes'};
        await tester.pumpWidget(_app(GameScreen(room: room)));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull, reason: '$junk');
      }
    });

    testWidgets('${kind.id}: صفحة الشرح', (tester) async {
      phone(tester);
      await tester.pumpWidget(_app(GameHelpPage(kind: kind)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });
  }

  // الكارت المقفول لازم يبقى بنفس اللون لكل الأدوار: اللي جنبك ميعرفش إنك الجاسوس / المافيا من اللون
  group('الكارت السري مقفول: نفس اللون لكل الأدوار', () {
    Future<(Color, Color)> card(WidgetTester tester, GameKind kind, void Function(GameRoom room) setup) async {
      phone(tester);
      final room = GameRoom(id: '00112233aabd', kind: kind, host: others.first, link: _Link())
        ..players = [me, ...others.take(3)]
        ..phase = RoomPhase.playing;
      setup(room);
      await tester.pumpWidget(_app(GameScreen(room: room)));
      await tester.pump(const Duration(milliseconds: 200));
      final box = find.byKey(const ValueKey('secret-card'));
      final hidden = tester.widget<StitchedBox>(box).color;
      await tester.tap(box);
      await tester.pump(const Duration(milliseconds: 300));
      final shown = tester.widget<StitchedBox>(box).color;
      expect(tester.takeException(), isNull);
      return (hidden, shown);
    }

    void spy(GameRoom room, bool isSpy) {
      room.view = {'phase': 'talk', 'cat': 'أكلات|Food', 'order': room.players, 'turn': me};
      room.local['role@${room.round}'] = isSpy ? {'spy': true} : {'spy': false, 'w': 0};
    }

    void mafia(GameRoom room, String role) {
      room.view = {'phase': 'talk', 'day': 1, 'alive': room.players, 'order': room.players};
      room.secret = {'role': role};
    }

    testWidgets('مين الجاسوس', (tester) async {
      final asSpy = await card(tester, GameKind.spy, (r) => spy(r, true));
      final asPlayer = await card(tester, GameKind.spy, (r) => spy(r, false));
      expect(asSpy.$1, asPlayer.$1);
      expect(asSpy.$2, isNot(asPlayer.$2)); // لما يتفتح بس، الجاسوس لونه غير
    });

    testWidgets('المافيا', (tester) async {
      final colors = [
        for (final role in ['mafia', 'citizen', 'doctor', 'detective'])
          await card(tester, GameKind.mafia, (r) => mafia(r, role)),
      ];
      expect(colors.map((c) => c.$1).toSet(), hasLength(1));
      expect(colors.first.$2, isNot(colors[1].$2));
    });
  });

  test('الأرقام العشوائية للقواعد بتيجي من Random.secure في التطبيق', () {
    // الغرفة من غير rng بتستخدم Random.secure (محدش يقدر يتوقع الأدوار أو الكروت)
    final room = GameRoom(id: '00112233aabb', kind: GameKind.mafia, host: me, link: _Link());
    expect(room.rng.runtimeType.toString(), Random.secure().runtimeType.toString());
  });

  // كان دايمًا "The other side" (بحرف كبير في نص الجملة) حتى لو اسم التاني معروف
  testWidgets('اللوبي بيقول اسم اللي مستنيينه', (tester) async {
    phone(tester);
    for (final (title, text) in [('كريم', 'مستنيين كريم يوافق'), (null, 'مستنيين الطرف التاني يوافق')]) {
      final room = GameRoom(id: '00112233aabe', kind: GameKind.xo, host: me, link: _Link(), autoStart: true)
        ..openLobby('أنا');
      await tester.pumpWidget(_app(GameScreen(room: room, title: title)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(text), findsOneWidget);
      room.close(RoomEnd.ended);
      await tester.pump();
    }
  });

  // اتشاف على الموبايلات: صاحب الغرفة كان بيشوف "مستنيين <اسمه هو> يبدأ" — هو اللي المفروض يدوس ابدأ
  testWidgets('لوبي الجروب: صاحب الغرفة يشوف "دوس ابدأ"، والباقي مستنيينه', (tester) async {
    phone(tester);
    for (final (host, text) in [(me, 'العدد كفاية — دوس ابدأ'), (others.first, 'مستنيين كريم يبدأ')]) {
      final room = GameRoom(id: '00112233aab0', kind: GameKind.spy, host: host, link: _Link())
        ..players = [me, others[0], others[1]];
      room.names
        ..[me] = 'أنا'
        ..[others[0]] = 'كريم'
        ..[others[1]] = 'سما';
      await tester.pumpWidget(_app(GameScreen(room: room)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(text), findsOneWidget);
      room.close(RoomEnd.ended);
      await tester.pump();
    }
  });

  // اتشاف على الموبايلات: "Tab، A16 won!" — فاصلة عربي في الإنجليزي
  testWidgets('الكسبانين: الفاصلة على قد اللغة', (tester) async {
    phone(tester);
    for (final (locale, text) in [(const Locale('en'), 'Karim, Sama won!'), (const Locale('ar'), 'كريم ، سما كسبوا!')]) {
      final room = GameRoom(id: '00112233aab1', kind: GameKind.spy, host: others[0], link: _Link())
        ..players = [me, others[0], others[1]]
        ..phase = RoomPhase.playing
        ..view = {
          'over': true,
          'win': [others[0], others[1]],
        };
      room.names
        ..[me] = 'Me'
        ..[others[0]] = locale.languageCode == 'en' ? 'Karim' : 'كريم'
        ..[others[1]] = locale.languageCode == 'en' ? 'Sama' : 'سما';
      await tester.pumpWidget(_app(GameScreen(room: room), locale: locale));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(text), findsOneWidget);
      room.close(RoomEnd.ended);
      await tester.pump();
    }
  });

  // "لعبة شغالة — ارجعلها" كان بيفضل فوق الشات بعد ما اللعبة تخلص
  test('شريط اللعبة: بيختفي لما تخلص، إلا لو التاني طالب دور تاني', () async {
    final l = await AppLocalizations.delegate.load(const Locale('ar'));
    final other = others.first;
    final room = GameRoom(id: '00112233aabf', kind: GameKind.xo, host: me, link: _Link(), autoStart: true)
      ..players = [me, other]
      ..phase = RoomPhase.playing;
    room.names[other] = 'كريم';
    room.view = {'turn': me};
    expect(GameRunningBanner.textFor(room, l), isNotNull);
    room.view = {'over': true};
    expect(GameRunningBanner.textFor(room, l), isNull);
    room.view = {'over': true, 'again': [other]};
    expect(GameRunningBanner.textFor(room, l), l.gameRematchAsked('كريم'));
    room.view = {'over': true, 'again': [other, me]};
    expect(GameRunningBanner.textFor(room, l), isNull);
    room.phase = RoomPhase.closed;
    expect(GameRunningBanner.textFor(room, l), isNull);
  });

  testWidgets('النتيجة: كل رقم جنب صاحبه (بالعربي من اليمين للشمال)', (tester) async {
    phone(tester);
    final other = others.first;
    final room = GameRoom(id: '00112233aabc', kind: GameKind.xo, host: me, link: _Link(), engineFactory: createEngine)
      ..players = [me, other];
    room.names[me] = 'أنا';
    room.names[other] = 'كريم';
    room.start();
    room.wins = {me: 3, other: 0};
    await tester.pumpWidget(_app(GameScreen(room: room)));
    await tester.pump(const Duration(milliseconds: 300));
    final myScore = tester.getCenter(find.byKey(const ValueKey('score-mine')));
    final theirScore = tester.getCenter(find.byKey(const ValueKey('score-other')));
    final myName = tester.getCenter(find.text('أنا').first);
    final theirName = tester.getCenter(find.text('كريم').first);
    // رقمي في نفس ناحية اسمي
    expect((myScore.dx > theirScore.dx), (myName.dx > theirName.dx));
    expect(tester.widget<Text>(find.byKey(const ValueKey('score-mine'))).data, '3');
    room.close(RoomEnd.ended);
    await tester.pump();
  });

  testWidgets('الإيموجي: بتفضل 4 ثواني، وكذا واحد من نفس الشخص بيتفرشوا (بحد أقصى 4)', (tester) async {
    phone(tester);
    final room = GameRoom(id: '00112233aabb', kind: GameKind.xo, host: me, link: _Link(), engineFactory: createEngine)
      ..players = [me, others.first];
    room.start();
    await tester.pumpWidget(_app(GameScreen(room: room)));
    for (final e in ['😂', '🔥', '👏', '😱', '🤝']) {
      room.react(e);
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(room.reactions.length, GameRoom.reactionSlots, reason: 'الأقدم بيمشي');
    expect(room.reactions.map((r) => r.slot).toSet().length, GameRoom.reactionSlots, reason: 'كل واحد في مكان');
    // في النص لسه باينة كلها
    await tester.pump(const Duration(milliseconds: 2500));
    expect(room.reactions.length, GameRoom.reactionSlots);
    expect(find.descendant(of: find.byType(FloatingReactions), matching: find.text('🤝')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 2000));
    expect(room.reactions, isEmpty);
    room.close(RoomEnd.ended);
    await tester.pump();
  });
}

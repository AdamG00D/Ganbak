import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/crypto/kdf.dart';
import '../core/crypto/sign.dart';
import '../core/diag.dart';
import '../core/profile/profile.dart';
import '../l10n/l10n.dart';
import '../widgets/cartoon_avatar.dart';
import 'mesh_link.dart';
import 'route_tags.dart';

/// نوع الجروب.
enum GroupMode {
  /// عام: أي حد يدخل.
  open('o'),

  /// خاص بكلمة سر.
  password('p'),

  /// خاص بطلب انضمام (صاحب الجروب بيوافق).
  ask('a'),

  /// سري: محدش يشوفه خالص، والدخول بدعوة من صاحبه أو مدير بس (1.6).
  secret('s');

  const GroupMode(this.wire);
  final String wire;

  /// مفتاحه عشوائي وبيتغير لما حد يتشال (بطلب انضمام / سري).
  bool get rotates => this == ask || this == secret;

  static GroupMode? fromWire(Object? w) {
    for (final m in values) {
      if (m.wire == w) return m;
    }
    return null;
  }
}

/// "شبكة وصل": الموبايل ده فاتح هوت سبوت من التطبيق، وده اسمه وكلمة سره (بيتبعت مع "أنا موجود").
/// الشبكة مفيهاش إنترنت — هي بس عشان اللي جنبه يتكلموا بالواي فاي بدل البلوتوث.
class WifiOffer {
  const WifiOffer({required this.ssid, required this.pass, this.security = 1});

  final String ssid;
  final String pass;

  /// 0 مفتوحة • 1 WPA2 • 2 WPA3 • 3 WPA3 مع WPA2.
  final int security;

  Map<String, dynamic> toWire() => {'s': ssid, 'p': pass, 'x': security};

  /// نص كود الـ QR بتاع الواي فاي (الكاميرا في أي موبايل بتفهمه): `WIFI:T:WPA;S:اسم;P:باسورد;;`
  String get qrText {
    String esc(String v) => v.replaceAllMapped(RegExp(r'[\\;,:"]'), (m) => '\\${m[0]}');
    final type = switch (security) {
      0 => 'nopass',
      2 => 'SAE',
      _ => 'WPA',
    };
    return security == 0 ? 'WIFI:T:nopass;S:${esc(ssid)};;' : 'WIFI:T:$type;S:${esc(ssid)};P:${esc(pass)};;';
  }

  static WifiOffer? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final s = raw['s'], p = raw['p'], x = raw['x'];
    if (s is! String || s.isEmpty || s.length > 32 || s.contains(RegExp(r'[\u0000-\u001f]'))) return null;
    final sec = x is num && x >= 0 && x <= 3 ? x.toInt() : 1;
    if (p is! String || p.length > 63 || (sec != 0 && p.length < 8)) return null;
    return WifiOffer(ssid: s, pass: p, security: sec);
  }

  @override
  bool operator ==(Object other) => other is WifiOffer && other.ssid == ssid && other.pass == pass;

  @override
  int get hashCode => Object.hash(ssid, pass);
}

/// استغاثة: الشخص ده محتاج مساعدة (بتتبعت مع "أنا موجود" طول ما هو مشغّلها — فبتوصل للشبكة كلها
/// حتى عن طريق النسخ القديمة اللي بتوصّل الإعلان زي ما هو).
class SosSignal {
  const SosSignal(this.text);

  /// اللي كتبه (مكانه أو اللي محتاجه) — ممكن يبقى فاضي.
  final String text;

  static const maxLength = 140;

  Map<String, dynamic> toWire() => {'t': text};

  static SosSignal? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final t = raw['t'];
    if (t is! String) return const SosSignal('');
    final clean = t.replaceAll(RegExp(r'[\u0000-\u001f]'), ' ').trim();
    return SosSignal(clean.length > maxLength ? clean.substring(0, maxLength) : clean);
  }

  @override
  bool operator ==(Object other) => other is SosSignal && other.text == text;

  @override
  int get hashCode => text.hashCode;
}

/// إعلان عن جروب (بيتبعت مع "أنا موجود" من كل عضو فيه).
class GroupAd {
  const GroupAd({
    required this.id,
    required this.name,
    required this.mode,
    required this.owner,
    this.check,
    this.digest,
  });

  final String id;
  final String name;
  final GroupMode mode;

  /// معرّف صاحب الجروب.
  final String owner;

  /// للجروبات بكلمة سر: قيمة نتأكد بيها إن الكلمة صح (من غير ما نكشفها).
  final String? check;

  /// بصمة حالة الإدارة عند العضو ده (الاسم، المديرين، اللي اتشالوا).
  final String? digest;

  Map<String, dynamic> toWire() => {'i': id, 'n': name, 'm': mode.wire, 'o': owner, 'c': ?check, 'h': ?digest};

  static GroupAd? fromWire(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['i'] ?? ''}';
    final owner = '${raw['o'] ?? ''}';
    final mode = GroupMode.fromWire(raw['m']);
    final name = Profile.cleanName('${raw['n'] ?? ''}');
    if (!MeshRouter.isId(id) || !MeshRouter.isId(owner) || mode == null || name.isEmpty) return null;
    final check = raw['c'];
    final digest = raw['h'];
    return GroupAd(
      id: id,
      name: name,
      mode: mode,
      owner: owner,
      check: check is String && check.length <= 64 ? check : null,
      digest: digest is String && digest.length <= 16 ? digest : null,
    );
  }
}

/// جهاز في الشبكة (جار مباشر أو واصلين له عن طريق أجهزة تانية).
class MeshNode {
  MeshNode(this.id, this.publicKey, [Uint8List? signKey]) : signKey = signKey ?? Uint8List(32);

  final String id;
  final Uint8List publicKey;

  /// مفتاح توقيعه (Ed25519) — بنتأكد بيه من رسايله في الجروبات.
  final Uint8List signKey;
  String name = '';
  int color = 0;
  String? avatar;

  /// رقم الأفاتار الكرتوني (لو مختار واحد).
  int? cartoon;
  List<GroupAd> groups = const [];

  /// جروبات خاصة بيعلنها بكود سري (الكود، وبصمة الحالة متغطية) — الأعضاء بس يعرفوها.
  List<(String, String?)> hiddenGroups = const [];

  /// فاتح "شبكة وصل" (null = لأ).
  WifiOffer? wifi;

  /// بيفهم الأكواد السرية بدل المعرّفات (1.6+).
  bool privateRoutes = false;

  /// عنده وصلة بلوتوث دلوقتي (`bt` في "أنا موجود")؟ لو أنا على واي فاي بس والطريق بيعدّي عليه، اللي ببعته
  /// بيكمّل على البلوتوث — فلازم أبعت على قد سرعته.
  bool bluetooth = false;

  /// باعت استغاثة (null = لأ).
  SosSignal? sos;
  DateTime lastSeen = DateTime.now();

  /// عدد القفزات لحد الجهاز ده (1 = جار مباشر).
  int hops = 1;

  /// آخر "أنا موجود" منه (عشان نوصّله للجيران الجداد على طول).
  String? _lastPresence;

  /// إمتى آخر "أنا موجود" موقّع وصل منه.
  DateTime _presenceAt = DateTime.now();
  DateTime _vouchLogged = DateTime.fromMillisecondsSinceEpoch(0);
}

class _Assembly {
  _Assembly(this.fid, this.total);
  final String fid;
  final int total;
  final StringBuffer buffer = StringBuffer();
  int next = 0;
}

/// موجّه الشبكة (Mesh): بيعرف مين موجود، وبيوصّل الرسايل لأبعد من الجيران المباشرين.
///
/// شكل الإطار:  `نوع|مصدر|وجهة|رقم|قفزات|المحتوى`
///   P  أنا موجود (بث للكل)         X  أنا خارج (بث)
///   D  بيانات محادثة خاصة (لجهاز)   U  رسالة تحكم JSON (لجهاز)
///   G  رسالة جروب (بث، الوجهة = معرّف الجروب)
///   H  تعارف بين جارين (مش بيتوجّه)
///   F  جزء من إطار أكبر من اللي الوصلة تستحمله: `F|رقم|جزء|العدد|المحتوى` (بين جارين بس)
///
/// • البث: كل جهاز بيعيد الإرسال مرة واحدة (بنتجاهل المكرر) لحد ما القفزات تخلص،
///   ومبنبعتش لجار إحنا عارفين إن اللي بعتلنا جاره هو كمان.
/// • الموجّه لجهاز: بنمشي في الطريق اللي آخر رسالة منه جت منه، ولو مش معروف بنبث.
/// • الموجّه مبيفهمش المحتوى: المحادثات الخاصة مشفرة من طرف لطرف فوقه.
class MeshRouter extends ChangeNotifier {
  MeshRouter({
    required this.link,
    required this.describe,
    required this.sign,
    this.presenceEvery = const Duration(seconds: 3),
    this.nodeTtl = const Duration(seconds: 11),
    this.presenceVouch = const Duration(minutes: 2),
  }) : myId = link.myId {
    link
      ..onUp = _onLinkUp
      ..onFrame = _onLinkFrame
      ..onDown = _onLinkDown
      ..isLinked = _nodeToLink.containsKey
      ..linkOf = ((id) => _nodeToLink[id]);
  }

  static const int maxHops = 6;

  /// أقصى طول لإطار بعد تجميع أجزائه.
  static const int maxAssembled = 256 * 1024;
  static const int _maxFragments = 64;
  static final RegExp _idPattern = RegExp(r'^[0-9a-f]{16}$');
  static bool isId(String s) => _idPattern.hasMatch(s);

  final MeshLink link;
  final String myId;

  /// بيانات "أنا موجود": {n: الاسم, c: اللون, k: المفتاح العام, a: هاش الصورة, e: أفاتار كرتوني, g: الجروبات}.
  final Map<String, dynamic> Function() describe;

  /// توقيع "أنا موجود" بمفتاحي (Ed25519، base64). الإعلان بيتبعت كده:
  /// `{d: "<json الإعلان + t>", sg: توقيع("wasl/presence/v2|" + d)}`.
  final Future<String> Function(List<int> data) sign;

  final Duration presenceEvery;
  final Duration nodeTtl;

  /// جار مباشر بيفضل موجود طول ما وصلته شغالة لحد المدة دي من آخر "أنا موجود" موقّع منه.
  final Duration presenceVouch;

  /// الأجهزة اللي واصلين لها دلوقتي.
  final Map<String, MeshNode> nodes = {};

  void Function(String src, String body)? onData;
  void Function(String group, String src, String body)? onGroup;
  void Function(String src, Map<String, dynamic> message)? onControl;
  void Function(MeshNode node)? onNodeUp;
  void Function(MeshNode node)? onNodeDown;

  /// حد بقى بيفهم الأكواد السرية (أو بطّل) — الـ hub بيحسب أكواده.
  VoidCallback? onRoutesChanged;

  final Map<String, String> _linkToNode = {};
  final Map<String, String> _nodeToLink = {};
  final Map<String, Timer> _unidentified = {};
  final Map<String, Set<String>> _neighborsOf = {};
  final Map<String, String> _routes = {};
  final Map<String, Future<void>> _queues = {};
  final Map<String, DateTime> _lastRx = {};
  final LinkedHashSet<String> _seen = LinkedHashSet<String>();
  final Map<String, String> _verifiedKeys = {};

  /// آخر إعلان اتأكدنا من توقيعه لكل جهاز (عشان منتأكدش من نفس الإعلان كل 3 ثواني) ووقته.
  final Map<String, String> _verifiedPresence = {};
  final Map<String, Map<String, dynamic>> _presenceData = {};
  final Map<String, int> _presenceTime = {};
  final Map<String, DateTime> _verifyAt = {};

  /// إعلاني المتوقّع (بيتجدد لما حاجة تتغير، أو كل [resignEvery]).
  String? _signedFor;
  String? _signedBody;
  DateTime _signedAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastT = 0;
  Future<void>? _signing;
  static const resignEvery = Duration(minutes: 5);
  final String _epoch = Kdf.hex(Kdf.randomBytes(3));
  int _counter = 0;
  int _fragCounter = 0;
  final Map<String, _Assembly> _assembling = {};
  Timer? _presenceTimer;
  Timer? _pruneTimer;
  Timer? _presenceSoon;
  bool _running = false;
  bool _disposed = false;

  bool get running => _running;

  /// وصلة ساكتة أكتر من كده تعتبر ميتة (كل جار بيبعت "أنا موجود" كل [presenceEvery]).
  Duration get linkTtl => presenceEvery * 3 + const Duration(milliseconds: 1500);

  /// عدد الجيران المباشرين.
  int get neighborCount => _nodeToLink.length;

  bool isDirect(String id) => _nodeToLink.containsKey(id);

  /// الطريق للجهاز ده بيعدّي على وصلة بطيئة (بلوتوث)؟ لو مش معروف (هنبث) يبقى آه لو فيه أي وصلة بطيئة.
  bool slowRouteTo(String id) {
    final linkId = _nodeToLink[id] ?? _nodeToLink[_routes[id]];
    if (linkId != null) return link.isSlow(linkId);
    return hasSlowLink;
  }

  /// فيه جار مباشر على وصلة بطيئة (بلوتوث)؟ البث بيعدّي على كل الوصلات، فالأبطأ هي اللي بتحدد.
  bool get hasSlowLink => _nodeToLink.values.any(link.isSlow);

  /// فيه بلوتوث في أي حتة في الشبكة (عندي، أو جهاز قال `bt`)؟ لو أنا على واي فاي بس وفيه موبايل كوبري، اللي
  /// ببعته بيتكوّم في طابور البلوتوث عنده و"أنا موجود" بتستنى وراه (اتشاف على الموبايلات: الشات بيقطع).
  bool get bluetoothInMesh => hasSlowLink || nodes.values.any((n) => n.bluetooth);

  /// الوصلة المباشرة للجهاز ده (null = مش جار مباشر).
  String? linkOf(String id) => _nodeToLink[id];

  /// نقدر نوصل للجهاز ده دلوقتي؟
  bool reachable(String id) => _nodeToLink.isNotEmpty && nodes.containsKey(id);

  int get maxFrame => link.maxFrame - 128;

  Future<void> start() async {
    if (_running) return;
    _running = true;
    _presenceTimer = Timer.periodic(presenceEvery, (_) => _sendPresence());
    _pruneTimer = Timer.periodic(const Duration(seconds: 2), (_) => _prune());
    await link.start();
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _presenceTimer?.cancel();
    _pruneTimer?.cancel();
    _presenceSoon?.cancel();
    try {
      await _broadcast(_frame('X', '*', ''), null).timeout(const Duration(seconds: 1));
    } catch (_) {}
    await link.stop();
    for (final t in _unidentified.values) {
      t.cancel();
    }
    _unidentified.clear();
    _assembling.clear();
    final gone = nodes.values.toList();
    nodes.clear();
    _routes.clear();
    _neighborsOf.clear();
    for (final n in gone) {
      onNodeDown?.call(n);
    }
    notifyListeners();
  }

  /// يبعت "أنا موجود" دلوقتي (بعد تغيير الاسم/الصورة/الجروبات).
  void announce() {
    _presenceSoon?.cancel();
    _presenceSoon = Timer(const Duration(milliseconds: 250), _sendPresence);
  }

  // ---------------- الإرسال ----------------

  /// بيانات محادثة خاصة لجهاز (ممكن تعدّي على أجهزة تانية).
  Future<void> sendData(String dst, String body) => _sendTo1('D', dst, body);

  /// رسالة تحكم لجهاز.
  Future<void> sendControl(String dst, Map<String, dynamic> message) => _sendTo1('U', dst, jsonEncode(message));

  /// الأكواد السرية (null = بالمعرّفات زي زمان). بنستخدمها بس مع اللي بيعلن إنه بيفهمها ([MeshNode.privateRoutes]).
  RouteTags? tags;

  Future<void> _sendTo1(String kind, String peer, String body) async {
    final t = tags;
    if (t == null || !(nodes[peer]?.privateRoutes ?? false)) return _unicast(_frame(kind, peer, body), peer, null);
    final pair = await t.outgoing(peer);
    if (pair == null) return _unicast(_frame(kind, peer, body), peer, null);
    final (src, dst) = pair;
    final pid = '$_epoch${(_counter++).toRadixString(36)}';
    _markSeen('$src$pid');
    final frame = '$kind|$src|$dst|$pid|$maxHops|$body';
    // جار مباشر: على وصلته على طول. غير كده: الطريق اللي آخر رسالة منه جت منه (بكوده)، أو بث.
    final direct = _nodeToLink[peer];
    if (direct != null) return _sendTo(direct, frame);
    return _unicast(frame, dst, null);
  }

  /// رسالة لكل أعضاء جروب (بث).
  Future<void> sendGroup(String groupId, String body) {
    if (_nodeToLink.isEmpty) return Future.error(StateError('alone'));
    return _broadcast(_frame('G', groupId, body), null);
  }

  String _frame(String kind, String dst, String body) {
    final pid = '$_epoch${(_counter++).toRadixString(36)}';
    _markSeen('$myId$pid');
    return '$kind|$myId|$dst|$pid|$maxHops|$body';
  }

  Future<void> _sendTo(String linkId, String frame) {
    final prev = _queues[linkId] ?? Future<void>.value();
    final next = prev.then((_) => _sendWhole(linkId, frame));
    _queues[linkId] = next.catchError((Object _) {});
    return next;
  }

  /// الإطار اللي أكبر من طاقة الوصلة (مثلاً جاي من الواي فاي ورايح بلوتوث) بيتقسم أجزاء.
  Future<void> _sendWhole(String linkId, String frame) async {
    final limit = link.frameLimit(linkId);
    if (frame.length <= limit) return link.send(linkId, frame);
    final size = limit - 40;
    final n = (frame.length + size - 1) ~/ size;
    if (size < 256 || n > _maxFragments) throw StateError('frame too big');
    final fid = (_fragCounter++).toRadixString(36);
    for (var i = 0; i < n; i++) {
      final end = (i + 1) * size;
      await link.send(linkId, 'F|$fid|$i|$n|${frame.substring(i * size, end > frame.length ? frame.length : end)}');
    }
  }

  Future<void> _broadcast(String frame, String? fromLink) {
    final from = fromLink == null ? null : _linkToNode[fromLink];
    final skip = from == null ? const <String>{} : (_neighborsOf[from] ?? const <String>{});
    final sends = <Future<void>>[];
    for (final e in _nodeToLink.entries) {
      if (e.value == fromLink || skip.contains(e.key)) continue;
      sends.add(_sendTo(e.value, frame).catchError((Object _) {}));
    }
    return Future.wait(sends);
  }

  Future<void> _unicast(String frame, String dst, String? fromLink) {
    final direct = _nodeToLink[dst];
    if (direct != null) return _sendTo(direct, frame);
    final via = _nodeToLink[_routes[dst] ?? ''];
    if (via != null && via != fromLink) return _sendTo(via, frame);
    if (_nodeToLink.isEmpty) return Future.error(StateError('unreachable'));
    // الطريق مش معروف: بث (الجهاز المقصود هيرد فالطريق يتعرف)
    final sends = <Future<void>>[];
    for (final l in _nodeToLink.values) {
      if (l != fromLink) sends.add(_sendTo(l, frame).catchError((Object _) {}));
    }
    return Future.wait(sends);
  }

  void _sendPresence() {
    if (!_running || _nodeToLink.isEmpty || _signing != null) return;
    final payload = {...describe(), 'nb': _nodeToLink.keys.toList()..sort(), if (hasSlowLink) 'bt': 1};
    final content = jsonEncode(payload);
    final now = DateTime.now();
    if (content == _signedFor && now.difference(_signedAt) < resignEvery && _signedBody != null) {
      _broadcast(_frame('P', '*', _signedBody!), null);
      return;
    }
    // الوقت بيزيد دايماً (حتى لو ساعة الموبايل رجعت لورا) عشان الإعلان الأقدم يترفض
    final t = now.millisecondsSinceEpoch > _lastT ? now.millisecondsSinceEpoch : _lastT + 1;
    final d = jsonEncode({...payload, 't': t});
    _signing = sign(utf8.encode('wasl/presence/v2|$d')).then((sg) {
      _lastT = t;
      _signedFor = content;
      _signedAt = now;
      _signedBody = jsonEncode({'d': d, 'sg': sg});
      if (_running && _nodeToLink.isNotEmpty) _broadcast(_frame('P', '*', _signedBody!), null);
    }).catchError((Object _) {}).whenComplete(() => _signing = null);
  }

  // ---------------- الوصلات ----------------

  void _onLinkUp(String linkId) {
    // لازم يعرّف نفسه خلال 8 ثواني
    _unidentified[linkId] = Timer(const Duration(seconds: 8), () => link.drop(linkId));
    _sendTo(linkId, 'H|$myId').catchError((Object _) {});
  }

  void _onLinkDown(String linkId) {
    Diag.log('mesh', 'link-down $linkId node=${Diag.short(_linkToNode[linkId])}');
    _unidentified.remove(linkId)?.cancel();
    _queues.remove(linkId);
    _lastRx.remove(linkId);
    _assembling.remove(linkId);
    final node = _linkToNode.remove(linkId);
    if (node == null) return;
    if (_nodeToLink[node] == linkId) {
      _nodeToLink.remove(node);
      _neighborsOf.remove(node);
      _routes.removeWhere((_, via) => via == node);
      // لو مفيش طريق تاني ليه هيختفي بسرعة (بدل ما نستنى المهلة كلها)
      final n = nodes[node];
      if (n != null) {
        final soon = DateTime.now().subtract(nodeTtl - const Duration(seconds: 4));
        if (n.lastSeen.isAfter(soon)) n.lastSeen = soon;
      }
      announce();
      notifyListeners();
    }
  }

  void _onHello(String linkId, String node) {
    if (!isId(node) || node == myId) {
      link.drop(linkId);
      return;
    }
    _unidentified.remove(linkId)?.cancel();
    final existing = _nodeToLink[node];
    if (existing != null && existing != linkId) {
      // وصلتين لنفس الجهاز: نخلّي اللي بدأها صاحب المعرّف الأصغر (الطرفين بيختاروا نفس الوصلة)
      // — إلا لو القديمة ساكتة (الجهاز قفل ورجع): الجديدة هي اللي شغالة.
      final smallerIsMe = myId.compareTo(node) < 0;
      final existingBySmaller = link.isOutgoing(existing) == smallerIsMe;
      final newBySmaller = link.isOutgoing(linkId) == smallerIsMe;
      final last = _lastRx[existing];
      final existingFresh = last != null && DateTime.now().difference(last) < presenceEvery * 2;
      // وصلة أسرع (واي فاي) بتاخد مكان الأبطأ (بلوتوث)، والعكس لأ
      final better = link.rank(linkId) - link.rank(existing);
      if (existingFresh && (better < 0 || (better == 0 && existingBySmaller && !newBySmaller))) {
        _linkToNode.remove(linkId);
        link.drop(linkId);
        return;
      }
      _linkToNode.remove(existing);
      _nodeToLink.remove(node);
      link.drop(existing);
    }
    _linkToNode[linkId] = node;
    _nodeToLink[node] = linkId;
    _routes.remove(node);
    // الجار الجديد يعرف على طول مين موجود
    for (final n in nodes.values) {
      final p = n._lastPresence;
      if (p != null && n.id != node) _sendTo(linkId, p).catchError((Object _) {});
    }
    _sendPresence();
    notifyListeners();
  }

  void _markSeen(String key) {
    _seen.add(key);
    if (_seen.length > 6000) {
      final drop = _seen.take(1500).toList();
      _seen.removeAll(drop);
    }
  }

  void _onLinkFrame(String linkId, String frame) {
    if (!_running || frame.length > maxAssembled + 512) return;
    _lastRx[linkId] = DateTime.now();
    _vouch(linkId);
    if (frame.startsWith('F|')) {
      final whole = _assemble(linkId, frame);
      if (whole != null) _onWholeFrame(linkId, whole);
      return;
    }
    _onWholeFrame(linkId, frame);
  }

  /// أي حاجة جاية على وصلة جار مباشر بتثبت إنه لسه موجود. من غيرها، "أنا موجود" بتاعته بتستنى ورا ملف كبير
  /// في طابور البلوتوث، فبيختفي من عندنا وسط النقل والمحادثة تقفل. بس لو كان فيه إعلان موقّع منه من قريب
  /// ([presenceVouch]) — الوصلة لوحدها مش إثبات على هويته.
  void _vouch(String linkId) {
    final id = _linkToNode[linkId];
    if (id == null || _nodeToLink[id] != linkId) return;
    final n = nodes[id];
    final now = DateTime.now();
    if (n != null && n.hops == 1 && now.difference(n._presenceAt) < presenceVouch) {
      // لوج بس لما الوصلة هي اللي منعته يختفي (إعلانه متأخر)، ومرة كل 5 ثواني بالكتير
      final late = now.difference(n._presenceAt);
      if (late > nodeTtl && Diag.enabled && now.difference(n._vouchLogged) > const Duration(seconds: 5)) {
        n._vouchLogged = now;
        Diag.log('mesh', 'vouch ${Diag.short(id)} presence-late=${late.inSeconds}s');
      }
      n.lastSeen = now;
    }
  }

  /// بيجمّع أجزاء إطار كبير (بتوصل بالترتيب على نفس الوصلة). يرجّع الإطار لما يكمل.
  String? _assemble(String linkId, String frame) {
    final a = frame.indexOf('|', 2);
    final b = a < 0 ? -1 : frame.indexOf('|', a + 1);
    final c = b < 0 ? -1 : frame.indexOf('|', b + 1);
    if (c < 0 || a > 12) return null;
    final fid = frame.substring(2, a);
    final i = int.tryParse(frame.substring(a + 1, b)) ?? -1;
    final n = int.tryParse(frame.substring(b + 1, c)) ?? 0;
    if (n < 2 || n > _maxFragments || i < 0 || i >= n) return null;
    var asm = _assembling[linkId];
    if (i == 0) {
      asm = _assembling[linkId] = _Assembly(fid, n);
    } else if (asm == null || asm.fid != fid || asm.total != n || asm.next != i) {
      _assembling.remove(linkId);
      return null;
    }
    asm.buffer.write(frame.substring(c + 1));
    asm.next++;
    if (asm.buffer.length > maxAssembled) {
      _assembling.remove(linkId);
      return null;
    }
    if (asm.next < n) return null;
    _assembling.remove(linkId);
    return asm.buffer.toString();
  }

  void _onWholeFrame(String linkId, String frame) {
    if (frame.startsWith('H|')) {
      _onHello(linkId, frame.substring(2));
      return;
    }
    final neighbor = _linkToNode[linkId];
    if (neighbor == null) return; // لسه معرّفش نفسه
    // نوع|مصدر|وجهة|رقم|قفزات|محتوى
    final parts = <String>[];
    var start = 0;
    for (var i = 0; i < 5; i++) {
      final bar = frame.indexOf('|', start);
      if (bar == -1) return;
      parts.add(frame.substring(start, bar));
      start = bar + 1;
    }
    final kind = parts[0], src = parts[1], dst = parts[2], pid = parts[3];
    final ttl = int.tryParse(parts[4]) ?? 0;
    if (!isId(src) || src == myId || pid.isEmpty || pid.length > 24 || ttl < 1 || ttl > maxHops) return;
    final key = '$src$pid';
    if (_seen.contains(key)) return;
    _markSeen(key);
    final body = frame.substring(start);

    // الطريق لصاحب الرسالة = الجار اللي جابها الأول
    if (src != neighbor) _routes[src] = neighbor;

    String forwarded() => '$kind|$src|$dst|$pid|${ttl - 1}|$body';

    switch (kind) {
      case 'P':
        _onPresence(src, body, hops: maxHops - ttl + 1, raw: ttl > 1 ? forwarded() : null);
        if (ttl > 1) _broadcast(forwarded(), linkId);
      case 'X':
        Diag.log('mesh', 'node-left ${Diag.short(src)}');
        _removeNode(src);
        if (ttl > 1) _broadcast(forwarded(), linkId);
      case 'G':
        if (!isId(dst)) return;
        if (ttl > 1) _broadcast(forwarded(), linkId);
        onGroup?.call(dst, src, body);
      case 'D' || 'U':
        // ليّا: بمعرّفي، أو بكود سري من حد بنستناه (المصدر بيتحوّل لمعرّفه)
        final from = dst == myId ? src : tags?.peerOf(src, dst);
        if (from != null) {
          if (kind == 'D') {
            onData?.call(from, body);
          } else {
            try {
              final m = jsonDecode(body);
              if (m is Map<String, dynamic>) onControl?.call(from, m);
            } catch (_) {}
          }
        } else if (ttl > 1 && isId(dst) && !(tags?.isMine(dst) ?? false)) {
          _unicast(forwarded(), dst, linkId).catchError((Object _) {});
        }
    }
  }

  // ---------------- مين موجود ----------------

  /// إعلان "أنا موجود" بعد ما نتأكد منه: المعرّف = هاش المفتاحين، والتوقيع صح، ومش أقدم من آخر إعلان شفناه.
  Future<Map<String, dynamic>?> _verifyPresence(String src, String body) async {
    if (body.length > 6000) return null;
    final Object? outer;
    try {
      outer = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (outer is! Map) return null;
    final d = outer['d'];
    if (d is! String) return null;
    if (_verifiedPresence[src] == d) return _presenceData[src];
    final Object? inner;
    try {
      inner = jsonDecode(d);
    } catch (_) {
      return null;
    }
    if (inner is! Map<String, dynamic>) return null;
    final k = Sign.key(inner['k']), sk = Sign.key(inner['s']);
    final t = inner['t'];
    if (k == null || sk == null || t is! int) return null;
    final keys = '${inner['k']}|${inner['s']}';
    if (_verifiedKeys[src] != keys) {
      if (await Profile.idOf(k, sk) != src) return null;
      _verifiedKeys[src] = keys;
    }
    if (t < (_presenceTime[src] ?? 0)) return null;
    // التأكد من التوقيع بياخد وقت: مرة كل نص ثانية بالكتير لكل جهاز (محدش يغرّقنا بإعلانات مزيفة)
    final now = DateTime.now();
    final last = _verifyAt[src];
    if (last != null && now.difference(last) < const Duration(milliseconds: 500)) return null;
    _verifyAt[src] = now;
    if (!await Sign.verify(sk, utf8.encode('wasl/presence/v2|$d'), outer['sg'])) return null;
    if (t < (_presenceTime[src] ?? 0)) return null;
    _presenceTime[src] = t;
    _verifiedPresence[src] = d;
    _presenceData[src] = inner;
    if (_verifyAt.length > 2000) _verifyAt.remove(_verifyAt.keys.first);
    if (_presenceTime.length > 2000) {
      final old = _presenceTime.keys.first;
      _presenceTime.remove(old);
      _verifiedPresence.remove(old);
      _presenceData.remove(old);
      _verifiedKeys.remove(old);
      _verifyAt.remove(old);
    }
    return inner;
  }

  /// الاستغاثة بتتقبل بس لو الإعلان جديد (محدش يعيد استغاثة قديمة بعد ما صاحبها وقفها).
  static const sosFreshness = Duration(minutes: 30);

  Future<void> _onPresence(String src, String body, {required int hops, String? raw}) async {
    final m = await _verifyPresence(src, body);
    if (m == null || !_running) return;
    final isNew = !nodes.containsKey(src);
    final node = nodes[src] ??= MeshNode(
      src,
      Uint8List.fromList(Sign.key(m['k'])!),
      Uint8List.fromList(Sign.key(m['s'])!),
    );
    final name = Profile.cleanName('${m['n'] ?? ''}');
    final color = (m['c'] as num?)?.toInt() ?? 0;
    final avatar = m['a'] is String && RegExp(r'^[0-9a-f]{12}$').hasMatch(m['a'] as String) ? m['a'] as String : null;
    final cartoon = CartoonAvatars.clean(m['e']);
    final groups = <GroupAd>[
      for (final g in (m['g'] as List? ?? const []).take(16))
        if (GroupAd.fromWire(g) case final GroupAd ad) ad,
    ];
    final hidden = <(String, String?)>[
      for (final x in (m['gt'] as List? ?? const []).take(16))
        if (x is Map && x['t'] is String && isId(x['t'] as String))
          (x['t'] as String, x['h'] is String && (x['h'] as String).length <= 16 ? x['h'] as String : null),
    ];
    final direct = isDirect(src);
    final newHops = direct ? 1 : hops.clamp(2, maxHops);
    final wifi = WifiOffer.fromWire(m['w']);
    final signedAt = DateTime.fromMillisecondsSinceEpoch(m['t'] as int);
    final sos = DateTime.now().difference(signedAt) > sosFreshness ? null : SosSignal.fromWire(m['sos']);
    final changed = isNew ||
        node.wifi != wifi ||
        node.sos != sos ||
        node.name != name ||
        node.color != color ||
        node.avatar != avatar ||
        node.cartoon != cartoon ||
        node.hops != newHops ||
        !_sameGroups(node.groups, groups) ||
        node.hiddenGroups.length != hidden.length ||
        [for (var i = 0; i < hidden.length; i++) if (node.hiddenGroups[i] != hidden[i]) i].isNotEmpty;
    final privateRoutes = m['pr'] == 1;
    node.bluetooth = m['bt'] == 1;
    if (node.privateRoutes != privateRoutes) {
      node.privateRoutes = privateRoutes;
      onRoutesChanged?.call();
    }
    node
      ..name = name.isEmpty ? tr.unknownName : name
      ..color = color
      ..avatar = avatar
      ..cartoon = cartoon
      ..groups = groups
      ..hiddenGroups = hidden
      ..wifi = wifi
      ..sos = sos
      ..hops = newHops
      ..lastSeen = DateTime.now()
      .._presenceAt = DateTime.now()
      .._lastPresence = raw;
    if (direct) {
      _neighborsOf[src] = {
        for (final n in (m['nb'] as List? ?? const []).take(32))
          if (n is String && isId(n)) n,
      };
    }
    if (isNew) {
      Diag.log('mesh', 'node-up ${Diag.short(src)} hops=$newHops');
      onNodeUp?.call(node);
    }
    if (changed) notifyListeners();
  }

  static bool _sameGroups(List<GroupAd> a, List<GroupAd> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].name != b[i].name || a[i].mode != b[i].mode || a[i].check != b[i].check || a[i].digest != b[i].digest) {
        return false;
      }
    }
    return true;
  }

  void _removeNode(String id) {
    final n = nodes.remove(id);
    if (n == null) return;
    _routes.remove(id);
    onNodeDown?.call(n);
    notifyListeners();
  }

  void _prune() {
    final now = DateTime.now();
    // وصلة ميتة (الجهاز اختفى من غير ما يقفل الاتصال): نقفلها عشان يقدر يرجع بوصلة جديدة
    for (final linkId in _linkToNode.keys.toList()) {
      final last = _lastRx[linkId];
      if (last != null && now.difference(last) > (link.silenceLimit(linkId) ?? linkTtl)) {
        Diag.log('mesh', 'link-silent $linkId ${now.difference(last).inMilliseconds}ms');
        link.drop(linkId);
      }
    }
    for (final n in nodes.values.toList()) {
      // جار مباشر وصلته لسه شغالة: بيفضل موجود لحد ما الوصلة نفسها تتقفل (البلوتوث ساعات بيقف ثواني)،
      // بشرط "أنا موجود" موقّع منه من قريب
      if (_nodeToLink.containsKey(n.id) && now.difference(n._presenceAt) < presenceVouch) continue;
      if (now.difference(n.lastSeen) > nodeTtl) {
        Diag.log('mesh', 'node-expired ${Diag.short(n.id)} presence=${now.difference(n._presenceAt).inSeconds}s');
        _removeNode(n.id);
      }
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _presenceTimer?.cancel();
    _pruneTimer?.cancel();
    _presenceSoon?.cancel();
    for (final t in _unidentified.values) {
      t.cancel();
    }
    super.dispose();
  }
}

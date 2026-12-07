import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/crypto/box.dart';
import '../../core/crypto/sign.dart';
import '../../core/crypto/kdf.dart';
import '../../core/diag.dart';
import '../../core/nav.dart';
import '../../core/platform/system_bridge.dart';
import '../../core/profile/names.dart';
import '../../core/profile/profile.dart';
import '../../core/settings/app_settings.dart';
import '../../core/storage/chat_store.dart';
import '../../l10n/l10n.dart';
import '../../mesh/dual_link.dart';
import '../../mesh/lan_link.dart';
import '../../mesh/mesh_link.dart';
import '../../mesh/mesh_router.dart';
import '../../mesh/route_tags.dart';
import '../../mesh/nearby_link.dart';
import '../../mesh/peer_link.dart';
import '../../widgets/avatar_render.dart';
import '../chat/call/call_controller.dart';
import '../chat/call/call_screen.dart';
import '../chat/core/chat_session.dart';
import '../games/core/game_center.dart';
import '../groups/group.dart';
import '../groups/group_tags.dart';
import '../groups/group_session.dart';
import '../mailbox/mailbox.dart';
import '../net/wasl_network.dart';

enum TransportKind {
  bluetooth,
  wifi,

  /// الاتنين مع بعض: الموبايل بيوصّل شبكة الواي فاي بالناس اللي على البلوتوث.
  both,
}

/// محادثة (خاصة أو جروب) عايشة طول ما الشبكة شغالة.
abstract class Conversation {
  Conversation(this.hub);

  final ChatHub hub;

  String get id;
  bool get isGroup;
  String get title;
  int get color;
  String? get avatar;

  /// رقم الأفاتار الكرتوني (للأشخاص).
  int? get cartoon => null;
  ChatSession get session;

  /// ألعاب المحادثة دي (الغرف وكروتها).
  late final GameCenter games;

  /// رسايل وصلت والمحادثة مش مفتوحة.
  int unread = 0;

  /// اختيار المستخدم للمحادثة دي (null = زي الإعداد العام).
  bool? saveOverride;

  /// المحادثة دي بتتحفظ على الجهاز؟
  bool get saved => saveOverride ?? AppSettings.instance.saveChats;

  DateTime lastActivity = DateTime.fromMillisecondsSinceEpoch(0);

  /// متثبتة فوق في القايمة.
  bool pinned = false;

  /// كتم الإشعارات: 0 = لأ • -1 = دايماً • غير كده = لحد الوقت ده (ملي ثانية).
  int mutedUntil = 0;

  bool get muted => mutedUntil == -1 || mutedUntil > DateTime.now().millisecondsSinceEpoch;

  /// آخر رسالة حقيقية (مش رسالة نظام — بس كروت الألعاب بتتحسب).
  ChatMessage? get lastMessage {
    for (final m in session.messages.reversed) {
      if (m.kind != MessageKind.system || m.game != null) return m;
    }
    return null;
  }

  Timer? _saveTimer;
  int _lastCount = 0;
}

/// محادثة خاصة مع شخص (مشفرة من طرف لطرف، وممكن تعدّي على أجهزة تانية في النص).
class DirectChat extends Conversation {
  DirectChat(
    super.hub, {
    required this.peerId,
    required this.publicKey,
    required String name,
    required int color,
    String? avatar,
    int? cartoon,
  })  : _title = name,
        _color = color,
        _avatar = avatar,
        _cartoon = cartoon;

  final String peerId;

  /// مفتاح هوية الشخص (null = لسه معرفناهوش، هنتأكد منه وقت الاتصال).
  Uint8List? publicKey;

  /// مفتاح توقيعه (من "أنا موجود" — المعرّف = هاش المفتاحين).
  Uint8List? signKey;

  String _title;
  int _color;
  String? _avatar;
  int? _cartoon;

  @override
  int? get cartoon => _cartoon;

  @override
  late final ChatSession session;

  /// المكالمات (الواي فاي بس) — بتتجهز أول مرة نحتاجها.
  CallController? call;

  /// الشخص ده على نفس الواي فاي معايا مباشرة؟ المكالمات والفيديو محتاجين كده: لو بعيد بقفزات، الطريق بيعدّي على
  /// بلوتوث عند موبايل في النص (حتى لو أنا على واي فاي بس) — المكالمة كانت بترن عندي ومبتوصلش عنده خالص.
  bool get directWifi {
    final l = hub.link;
    final direct = hub.router?.linkOf(peerId);
    if (l == null || direct == null || !l.supportsVideo) return false;
    return l is! DualLink || l.isWifi(direct);
  }

  /// أقدر أكلّمه دلوقتي؟
  bool get canCall => (hub.link?.supportsCalls ?? false) && directWifi;

  late final PeerLink _peer;
  int _attempts = 0;
  Timer? _redial;

  /// المحادثة دي فيها نشاط (أنا فتحتها أو هو): نحافظ على الاتصال.
  bool active = false;

  /// أنا اللي فتحتها (فتظهر في القايمة حتى لو لسه فاضية).
  bool opened = false;

  @override
  String get id => peerId;

  @override
  bool get isGroup => false;

  /// الاسم اللي سمّيته بيه عندي (لو فيه) — بيظهر بدل اسمه.
  String? nickname;

  @override
  String get title => nickname ?? _title;

  /// اسمه هو (اللي جاي من "أنا موجود").
  String get ownName => _title;

  @override
  int get color => _color;

  @override
  String? get avatar => _avatar;

  /// الشخص واصلين له دلوقتي (مباشرة أو عن طريق أجهزة تانية).
  bool get online => hub.router?.reachable(peerId) ?? false;

  bool get blocked => ChatStore.instance.blocked.contains(peerId);

  /// يفتح قناة مشفرة مع الشخص (لو واصلين له ومفيش قناة شغالة).
  void connect() {
    active = true;
    if (hub.router == null || !online || blocked) return;
    _peer.dial();
  }

  void _onClosed(String reason) {
    _redial?.cancel();
    if (!active || reason == 'protocol' || reason == 'bye' || reason == 'local') return;
    // الاتصال وقع والشخص لسه موجود: نجرب تاني (بمهلة بتزيد)
    if (_attempts >= 4) return;
    final wait = Duration(seconds: 2 + _attempts * 4);
    _attempts++;
    _redial = Timer(wait, () {
      if (online && session.state == SessionState.disconnected) connect();
    });
  }

  void _dispose() {
    _redial?.cancel();
    _saveTimer?.cancel();
    call?.dispose();
    games
      ..closeAll()
      ..dispose();
    session.dispose();
  }
}

/// طلب انضمام لجروب (بيظهر لصاحب الجروب).
/// دعوة لجروب وصلتني من حد ("فلان بيدعوك").
class GroupInvite {
  GroupInvite(this.ad, this.key, this.fromId, this.fromName);
  final GroupAd ad;

  /// مفتاح الجروب — null في جروب بطلب انضمام لو اللي دعاني مش صاحبه (الدخول محتاج موافقة صاحبه).
  final Uint8List? key;
  final String fromId;
  final String fromName;
}

class JoinRequest {
  JoinRequest(this.groupId, this.nodeId, this.name, this.color, this.avatar, this.cartoon, {this.invitedBy});
  final String groupId;

  /// اسم العضو اللي دعاه (لو جه بدعوة).
  final String? invitedBy;
  final String nodeId;
  final String name;
  final int color;
  final String? avatar;
  final int? cartoon;
}

/// جروب أنا عضو فيه.
class GroupChat extends Conversation {
  GroupChat(super.hub, this.info);

  final GroupInfo info;

  @override
  late final GroupSession session;

  @override
  String get id => info.id;

  @override
  bool get isGroup => true;

  @override
  String get title => info.name;

  @override
  int get color => int.parse(info.id.substring(0, 6), radix: 16);

  @override
  String? get avatar => null;

  bool get iAmOwner => info.owner == hub.myId;

  /// صاحب الجروب أو مدير فيه.
  bool get iAmAdmin => info.isAdmin(hub.myId);

  /// طلبات انضمام مستنية موافقتي (لو أنا صاحب الجروب).
  final List<JoinRequest> requests = [];

  /// الأعضاء اللي واصلين لهم دلوقتي.
  List<MeshNode> get members => hub.membersOf(info.id);

  void _dispose() {
    _saveTimer?.cancel();
    games
      ..closeAll()
      ..dispose();
    session.dispose();
  }
}

/// جروب ظاهر حواليك ولسه مدخلتوش.
class NearbyGroup {
  NearbyGroup(this.ad, this.members);
  final GroupAd ad;
  final int members;
}

/// مركز الشات: الشبكة (Mesh) + المحادثات + الجروبات + الإشعارات.
///
/// بيشتغل لما المستخدم يختار بلوتوث أو واي فاي، وبيفضل شغال (بخدمة في المقدمة)
/// لحد ما يرجع لصفحة الاختيار أو يقفل التطبيق.
class ChatHub extends ChangeNotifier with WidgetsBindingObserver {
  ChatHub._() {
    WidgetsBinding.instance.addObserver(this);
    AppSettings.instance.addListener(_onSettingsChanged);
    ProfileStore.instance.addListener(_onProfileChanged);
  }
  static final ChatHub instance = ChatHub._();

  final ChatStore _store = ChatStore.instance;

  TransportKind? kind;
  MeshLink? link;
  MeshRouter? router;

  final Map<String, DirectChat> _directs = {};
  final Map<String, GroupChat> _groups = {};

  /// جروبات بعتنا طلب انضمام ليها ومستنيين الرد.
  final Set<String> pendingJoins = {};

  /// دعوات لجروبات مستنية ردّي.
  final List<GroupInvite> invites = [];

  /// آخر نتيجة لطلب انضمام (للواجهة): معرّف الجروب ← اتقبل؟
  final StreamController<(GroupAd, bool)> _joinResults = StreamController.broadcast();
  Stream<(GroupAd, bool)> get joinResults => _joinResults.stream;

  final Map<String, GroupAd> _requestedAds = {};
  final Map<String, DateTime> _avatarAsked = {};

  /// تنبيهات للمستخدم (اتشلت من جروب...) — الواجهة بتعرضها.
  final StreamController<String> _notices = StreamController.broadcast();
  Stream<String> get notices => _notices.stream;

  /// آخر مرة بعتنا حالة الجروب/أمر إزالة لعضو (عشان منكررش كل ثانية).
  final Map<String, DateTime> _syncedAt = {};
  /// شاشات المحادثات المفتوحة فوق بعض (آخر واحدة هي اللي قدام المستخدم).
  final List<Conversation> _visibleStack = [];
  Conversation? get _visible => _visibleStack.lastOrNull;

  /// الواجهة بتسجّل هنا عشان تفتح محادثة (من إشعار).
  void Function(Conversation c)? onOpenConversation;
  String? _pendingOpen;
  bool _foreground = true;
  bool _pendingCallScreen = false;
  DirectChat? _callChat;
  bool _disposed = false;

  /// لو التطبيق مقفول بالرقم السري: شاشة المكالمة تستنى لحد ما يتفتح.
  bool Function() isLocked = () => false;

  Profile get _me => ProfileStore.instance.current!;
  String get myId => _me.id;
  int get myColor => _me.color;
  String? get myAvatar => _me.avatarHash;
  int? get myCartoon => _me.cartoon;
  bool get running => router != null;

  // ---------------- التشغيل ----------------

  /// يبدأ الشبكة على البلوتوث أو الواي فاي.
  /// [testLink]: للاختبارات وصور الشاشات بس (شبكة وهمية في الذاكرة) — التطبيق مبيبعتهاش أبداً.
  Future<void> start(TransportKind k, {@visibleForTesting MeshLink? testLink}) async {
    await stop();
    await _store.load();
    kind = k;
    final MeshLink l = testLink ?? switch (k) {
      TransportKind.wifi => LanLink(myId),
      TransportKind.bluetooth => NearbyLink(myId),
      TransportKind.both => DualLink(myId),
    };
    link = l;
    l.addListener(notifyListeners);
    final r = MeshRouter(link: l, describe: _describe, sign: _me.sign);
    router = r;
    r
      ..onData = _onData
      ..onGroup = _onGroup
      ..onControl = _onControl
      ..onNodeUp = _onNodeUp
      ..onNodeDown = _onNodeDown
      ..addListener(_onRouterChanged);
    _startMail(r);
    _startRouteTags(r);

    // المحادثات المحفوظة والجروبات اللي أنا فيها
    for (final sc in _store.index.values.toList()) {
      if (sc.isGroup) continue;
      final pk = sc.publicKey;
      final chat = _newDirect(
        sc.id,
        pk == null ? null : base64.decode(pk),
        sc.name,
        sc.color,
        sc.avatar,
        sc.cartoon,
        signKey: sc.signKey == null ? null : Uint8List.fromList(Sign.key(sc.signKey) ?? const []),
      )
        ..saveOverride = sc.saveOverride
        ..unread = sc.unread
        ..lastActivity = DateTime.fromMillisecondsSinceEpoch(sc.lastActivity);
      chat.session.verifiedPeerKey = sc.verifiedKey;
      _applyPrefs(chat);
      await _loadSaved(chat);
    }
    for (final g in _store.groups.values.toList()) {
      final chat = _newGroup(g);
      _applyPrefs(chat);
      final sc = _store.index[g.id];
      if (sc != null) {
        chat
          ..saveOverride = sc.saveOverride
          ..unread = sc.unread
          ..lastActivity = DateTime.fromMillisecondsSinceEpoch(sc.lastActivity);
        await _loadSaved(chat);
      }
    }
    await _restoreOutbox();
    notifyListeners();

    // إذن الإشعارات (أندرويد 13+) — للإشعار الثابت وإشعار الرسايل
    try {
      final st = await Permission.notification.status;
      if (!st.isGranted && !st.isPermanentlyDenied) await Permission.notification.request();
    } catch (_) {}
    SystemBridge.listenNotifications(
      onOpen: openFromNotification,
      onReply: _replyFromNotification,
      onRead: _readFromNotification,
      onSystem: WaslNetwork.instance.onSystemEvent,
    );
    WaslNetwork.instance
      ..onOfferChanged = (() => router?.announce())
      ..onNotice = _notices.add;
    await SystemBridge.startChatService();
    await r.start();
    notifyListeners();
    // التطبيق اتفتح من إشعار محادثة
    final pending = await SystemBridge.takePendingChat();
    if (pending != null) openFromNotification(pending);
  }

  /// يقفل الشبكة. المحادثات اللي مش محفوظة بتتمسح.
  Future<void> stop() async {
    final r = router;
    final l = link;
    if (r == null || l == null) return;
    router = null;
    link = null;
    kind = null;
    _visibleStack.clear();
    _pendingOpen = null;
    // المحادثات اللي مش محفوظة مبتسيبش أثر: حتى التثبيت والكتم بتوعها بيتمسحوا
    final gone = [
      for (final c in _directs.values)
        if (!c.saved) c.id,
    ];
    if (gone.any(_store.prefs.containsKey)) {
      gone.forEach(_store.prefs.remove);
      await _store.savePrefs();
    }
    _pendingCallScreen = false;
    _callChat = null;
    // شبكة وصل اللي فتحناها بتتقفل، واللي دخلناها بنخرج منها
    await WaslNetwork.instance.shutdown();
    mySos = null;
    _sosAlerted.clear();
    sosDismissed.clear();
    _mailTimer?.cancel();
    _mailTimer = null;
    _mailTick?.cancel();
    _mailTick = null;
    _tagsTimer?.cancel();
    _tagsTimer = null;
    _routeKeys.clear();
    mail?.clear();
    mail = null;
    _queuedBubbles.clear();
    pendingJoins.clear();
    invites.clear();
    _requestedAds.clear();
    _syncedAt.clear();
    // الألعاب اللي أنا صاحبها بتتقفل عند الكل
    for (final c in [..._directs.values, ..._groups.values]) {
      c.games.closeAll();
    }
    // نحفظ آخر حالة وبعدين نبلّغ الناس إننا خارجين
    for (final c in [..._directs.values, ..._groups.values]) {
      c._saveTimer?.cancel();
      await _persist(c);
    }
    try {
      await Future.wait([
        for (final c in _directs.values) c.session.detach(),
      ]).timeout(const Duration(milliseconds: 1200));
    } catch (_) {}
    for (final c in _directs.values) {
      c._dispose();
    }
    for (final g in _groups.values) {
      g._dispose();
    }
    _directs.clear();
    _groups.clear();
    r.removeListener(_onRouterChanged);
    l.removeListener(notifyListeners);
    await r.stop();
    r.dispose();
    l.dispose();
    await SystemBridge.stopChatService();
    await SystemBridge.clearNotifications();
    notifyListeners();
  }

  Map<String, dynamic> _describe() => {
        'n': _me.name,
        'c': _me.color,
        'k': base64.encode(_me.publicKey),
        's': base64.encode(_me.signKey),
        'pr': 1,
        'a': ?_me.avatarHash,
        'e': ?_me.cartoon,
        // العام، وصاحب الجروب/المديرين: إعلان عادي • العضو العادي في جروب خاص: كود سري بس
        'g': [
          for (final g in _groups.values.take(16))
            if (!_hiddenIn(g)) g.info.ad.toWire(),
        ],
        'gt': [
          for (final g in _groups.values.take(16))
            if (_hiddenIn(g)) _hiddenAd(g),
        ],
        'w': ?WaslNetwork.instance.hosted?.toWire(),
        'sos': ?mySos?.toWire(),
      };

  // ---------------- القوايم (للواجهة) ----------------

  /// كل المحادثات (الأحدث فوق).
  List<Conversation> get conversations {
    final list = <Conversation>[
      ..._directs.values.where((c) => c.lastMessage != null || c.opened),
      ..._groups.values,
    ];
    // المتثبتة فوق، وبعدها الأحدث
    list.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.lastActivity.compareTo(a.lastActivity);
    });
    return list;
  }

  List<DirectChat> get directChats => conversations.whereType<DirectChat>().toList();
  List<GroupChat> get groupChats => conversations.whereType<GroupChat>().toList();

  /// الناس اللي واصلين لهم دلوقتي.
  List<MeshNode> get people {
    final list = (router?.nodes.values ?? const <MeshNode>[])
        .where((n) => !_store.blocked.contains(n.id))
        .toList();
    list.sort((a, b) {
      final h = a.hops.compareTo(b.hops);
      return h != 0 ? h : a.name.compareTo(b.name);
    });
    return list;
  }

  /// جروبات ظاهرة حواليك ومدخلتهاش.
  List<NearbyGroup> get nearbyGroups {
    final ads = <String, GroupAd>{};
    final count = <String, int>{};
    for (final n in router?.nodes.values ?? const <MeshNode>[]) {
      if (_store.blocked.contains(n.id)) continue;
      for (final g in n.groups) {
        if (_groups.containsKey(g.id)) continue;
        ads.putIfAbsent(g.id, () => g);
        count[g.id] = (count[g.id] ?? 0) + 1;
      }
    }
    final list = [for (final a in ads.values) NearbyGroup(a, count[a.id] ?? 0)];
    list.sort((a, b) => a.ad.name.compareTo(b.ad.name));
    return list;
  }

  List<MeshNode> membersOf(String groupId) {
    final key = _groups[groupId]?.info.key;
    return [
      for (final n in router?.nodes.values ?? const <MeshNode>[])
        if (n.groups.any((g) => g.id == groupId) ||
            (key != null && n.hiddenGroups.any((h) => GroupTags.matches(key, n.id, h.$1))))
          n,
    ];
  }

  /// عضويتي في الجروب ده مخفية؟ (جروب خاص وأنا مش صاحبه ولا مدير)
  bool _hiddenIn(GroupChat g) =>
      g.info.mode == GroupMode.secret || (g.info.mode != GroupMode.open && !g.iAmAdmin);

  Map<String, dynamic> _hiddenAd(GroupChat g) {
    final key = g.info.key;
    final tag = GroupTags.tag(key, myId, GroupTags.epochAt(DateTime.now()));
    return {'t': tag, 'h': GroupTags.hideDigest(key, tag, g.info.digest)};
  }

  /// بصمة حالة الإدارة اللي [n] بيعلنها للجروب ده (عادي أو مخفي) — null = مش عضو.
  (bool, String?)? _adDigest(MeshNode n, GroupChat g) {
    final ad = n.groups.where((a) => a.id == g.id).firstOrNull;
    if (ad != null) return (true, ad.digest);
    for (final (tag, h) in n.hiddenGroups) {
      if (GroupTags.matches(g.info.key, n.id, tag)) {
        return (true, h == null ? null : GroupTags.showDigest(g.info.key, tag, h));
      }
    }
    return null;
  }

  int get totalUnread =>
      _directs.values.fold(0, (s, c) => s + c.unread) + _groups.values.fold(0, (s, c) => s + c.unread);

  int get directUnread => _directs.values.fold(0, (s, c) => s + c.unread);

  /// طلبات انضمام مستنية ردّي (في كل جروباتي).
  int get groupRequests => _groups.values.fold(0, (s, c) => s + c.requests.length);
  int get groupUnread =>
      _groups.values.fold(0, (s, c) => s + c.unread) + _groups.values.fold(0, (s, c) => s + c.requests.length);

  DirectChat? directFor(String peerId) => _directs[peerId];
  GroupChat? groupFor(String groupId) => _groups[groupId];
  MeshNode? nodeFor(String id) => router?.nodes[id];

  // ---------------- المحادثات الخاصة ----------------

  DirectChat _newDirect(
    String peerId,
    Uint8List? pub,
    String name,
    int color,
    String? avatar,
    int? cartoon, {
    Uint8List? signKey,
  }) {
    final l = link!;
    final chat = DirectChat(
      this,
      peerId: peerId,
      publicKey: pub,
      name: name,
      color: color,
      avatar: avatar,
      cartoon: cartoon,
    )..signKey = signKey ?? router?.nodes[peerId]?.signKey;
    final s = ChatSession(
      myName: _me.name,
      allowVideo: l.supportsVideo,
      maxFileBytes: l.directFileLimit,
      identity: _me.keyPair,
      myStaticKey: _me.publicKey,
      expectedPeerKey: pub,
      peerName: name,
    )..nameFromNetwork = true;
    chat.session = s;
    final r = router!;
    chat._peer = PeerLink(
      myId: myId,
      peerId: peerId,
      session: s,
      send: (body) => r.sendData(peerId, body),
      maxFrame: () => r.maxFrame,
    );
    s
      // الطريق بطيء لو أول وصلة بلوتوث، أو لو الشخص مش جاري على الواي فاي وفيه بلوتوث في أي حتة في الشبكة
      // (موبايل كوبري في النص هيكمّل بيه على البلوتوث)
      ..slowRoute = (() => r.slowRouteTo(peerId) || (!chat.directWifi && r.bluetoothInMesh))
      ..directWifi = (() => chat.directWifi)
      ..verifyPeer = (key) async {
        final bytes = base64.decode(key);
        // مفتاح التوقيع من "أنا موجود" (أو المحفوظ) — المعرّف لازم يطلع هاش المفتاحين
        final sk = router?.nodes[peerId]?.signKey ?? chat.signKey;
        if (sk == null || await Profile.idOf(bytes, sk) != peerId) return false;
        chat.publicKey ??= bytes;
        chat.signKey ??= sk;
        return true;
      }
      ..onChannelClosed = chat._onClosed
      ..onIncomingMessage = ((m) => _onIncoming(chat, m))
      ..onReaction = ((m, e, who) => _onReaction(chat, m, e, who))
      ..addListener(() => _onSessionChanged(chat));
    if (l.supportsCalls) {
      // أول إشارة مكالمة توصل بتجهّز المتحكم وبعدين بتتسلّمله
      late final void Function(Map<String, dynamic>) first;
      first = (signal) {
        ensureCall(chat);
        // المتحكم بدّل المعالج بتاعه مكان ده
        if (!identical(s.onCallSignal, first)) s.onCallSignal?.call(signal);
      };
      s.onCallSignal = first;
    }
    chat.games = GameCenter(
      transport: _DirectGames(this, chat),
      session: s,
      group: false,
      onInvite: (card) => _onIncoming(chat, card),
    );
    s.onGamePacket = (m) => chat.games.receive(peerId, m, private: false);
    // الشخص مش موجود: الرسالة تستنى صاحبها
    s
      ..canQueue = (() => canQueueFor(chat))
      ..sendOffline = ((text) => _sendOffline(chat, text));
    _directs[peerId] = chat;
    return chat;
  }

  /// يفتح (أو ينشئ) محادثة خاصة مع شخص ظاهر في الشبكة.
  DirectChat? openDirect(String peerId) {
    var chat = _directs[peerId];
    if (chat == null) {
      final node = router?.nodes[peerId];
      if (node == null || link == null) return null;
      chat = _newDirect(peerId, node.publicKey, node.name, node.color, node.avatar, node.cartoon);
      chat.lastActivity = DateTime.now();
    }
    chat
      ..opened = true
      .._attempts = 0
      ..connect();
    notifyListeners();
    return chat;
  }

  void _onData(String src, String body) {
    if (_store.blocked.contains(src)) return;
    var chat = _directs[src];
    if (chat == null) {
      if (!PeerLink.isHello(body)) return;
      final node = router?.nodes[src];
      chat = _newDirect(src, node?.publicKey, node?.name ?? tr.personNearby, node?.color ?? 0, node?.avatar, node?.cartoon);
      chat.lastActivity = DateTime.now();
    }
    if (chat._peer.onFrame(body)) chat.active = true;
  }

  void _onNodeUp(MeshNode n) {
    _syncNode(n);
    final chat = _directs[n.id];
    if (chat != null && chat.active && chat.session.state != SessionState.ready) {
      chat._attempts = 0;
      // صاحب المعرّف الأصغر بيبدأ على طول، والتاني بعد لحظة لو مفيش حاجة حصلت
      final delay = myId.compareTo(n.id) < 0 ? Duration.zero : const Duration(seconds: 3);
      chat._redial?.cancel();
      chat._redial = Timer(delay, () {
        if (chat.online && chat.session.state != SessionState.ready) chat.connect();
      });
    }
    // صاحب جروب كنا مستنيين نبعتله طلب
    for (final id in pendingJoins.toList()) {
      final ad = _requestedAds[id];
      if (ad != null && ad.owner == n.id) router?.sendControl(n.id, {'t': 'gj', 'g': id}).catchError((Object _) {});
    }
  }

  void _onNodeDown(MeshNode n) {
    for (final c in [..._directs.values, ..._groups.values]) {
      c.games.nodeDown(n.id);
    }
    final chat = _directs[n.id];
    if (chat != null) {
      Diag.log('hub', 'node-down ${Diag.short(n.id)} detach state=${chat.session.state.name}');
      chat._redial?.cancel();
      chat.session.detach(sayBye: false);
    }
    for (final g in _groups.values) {
      g.requests.removeWhere((r) => r.nodeId == n.id);
    }
  }

  void _applyPrefs(Conversation c) {
    final p = _store.prefs[c.id];
    if (p == null) return;
    c
      ..pinned = p.pinned
      ..mutedUntil = p.mutedUntil;
    if (c is DirectChat) c.nickname = p.nickname;
  }

  void _forgetPrefs(String id) {
    if (_store.prefs.remove(id) != null) _store.savePrefs();
  }

  ChatPrefs _prefsOf(Conversation c) => _store.prefs.putIfAbsent(c.id, ChatPrefs.new);

  /// اسم من عندي للشخص (null أو فاضي = أشيله). بيتحفظ مع إعدادات المحادثة.
  Future<void> setNickname(DirectChat c, String? nickname) async {
    final n = nickname == null ? '' : Profile.cleanName(nickname);
    c.nickname = n.isEmpty ? null : n;
    _prefsOf(c).nickname = c.nickname;
    c.session.notifyListeners();
    notifyListeners();
    await _store.savePrefs();
  }

  /// شخص "أعرفه": محفوظ، أو موثّق، أو اتكلمنا (رسالة مش من النظام)، أو سمّيته باسم.
  bool isKnown(DirectChat c) =>
      c.saved ||
      c.nickname != null ||
      c.session.verifiedPeerKey != null ||
      c.session.messages.any((m) => m.kind != MessageKind.system);

  /// [id] ظاهر باسم واحد أعرفه، بس هو مش هو؟ يرجّع اسم اللي أعرفه (للتحذير) أو null.
  String? impostorOf(String id, String name) {
    final mine = _directs[id];
    if (mine != null && isKnown(mine)) return null;
    for (final c in _directs.values) {
      if (c.peerId == id || !isKnown(c)) continue;
      if (NameMatch.same(name, c.ownName) || (c.nickname != null && NameMatch.same(name, c.nickname!))) return c.title;
    }
    return null;
  }

  /// فيه حد تاني ظاهر دلوقتي بنفس اسم [n]؟ (عشان نبيّن البصمة جنب الاسم)
  bool nameShared(MeshNode n) => people.any((o) => o.id != n.id && NameMatch.same(o.name, n.name));

  /// تثبيت المحادثة فوق في القايمة.
  Future<void> setPinned(Conversation c, bool pinned) async {
    c.pinned = pinned;
    _prefsOf(c).pinned = pinned;
    notifyListeners();
    await _store.savePrefs();
  }

  /// كتم إشعارات المحادثة: [duration] مدة، أو [forever]، أو الاتنين null = إلغاء الكتم.
  /// المنشن في الجروب بيتبعتله إشعار حتى لو مكتوم.
  Future<void> setMuted(Conversation c, {Duration? duration, bool forever = false}) async {
    c.mutedUntil = forever
        ? -1
        : duration == null
            ? 0
            : DateTime.now().add(duration).millisecondsSinceEpoch;
    _prefsOf(c).mutedUntil = c.mutedUntil;
    if (c.muted) SystemBridge.cancelNotification(c.id);
    notifyListeners();
    await _store.savePrefs();
  }

  /// الاسم/اللون/الصورة اتغيروا عند حد: نحدّث محادثته.
  void _syncNode(MeshNode n) {
    final chat = _directs[n.id];
    if (chat != null) {
      final changed =
          chat._title != n.name || chat._color != n.color || chat._avatar != n.avatar || chat._cartoon != n.cartoon;
      chat
        .._title = n.name
        .._color = n.color
        .._avatar = n.avatar
        .._cartoon = n.cartoon
        ..publicKey ??= n.publicKey
        ..signKey ??= n.signKey;
      chat.session.peerName = n.name;
      if (changed) _schedulePersist(chat);
    }
    final a = n.avatar;
    if (a != null && !Avatars.has(a)) {
      final last = _avatarAsked[a];
      if (last == null || DateTime.now().difference(last) > const Duration(seconds: 20)) {
        _avatarAsked[a] = DateTime.now();
        router?.sendControl(n.id, {'t': 'av?', 'h': a}).catchError((Object _) {});
      }
    }
  }

  void _onRouterChanged() {
    for (final n in router?.nodes.values ?? const <MeshNode>[]) {
      _syncNode(n);
    }
    _checkSos();
    _mailSoon();
    _syncGroups();
    notifyListeners();
  }

  // ---------------- الجروبات ----------------

  GroupChat _newGroup(GroupInfo info) {
    final l = link!;
    final r = router!;
    final chat = GroupChat(this, info);
    final s = GroupSession(
      groupId: info.id,
      groupKey: info.key,
      myId: myId,
      myName: _me.name,
      transmit: (body) => r.sendGroup(info.id, body),
      online: () => r.neighborCount > 0,
      chunkSize: ChatSession.chunkSizeFor(r.maxFrame).clamp(4096, 48 * 1024),
      // البث بيعدّي على كل الوصلات: لو فيه بلوتوث في أي حتة (حتى عند موبايل كوبري) نبعت على قد سرعته
      pacing: (bytes) =>
          r.bluetoothInMesh ? MeshLink.paceFor(bytes, NearbyLink.floodBytesPerSecond) : Duration.zero,
      allowVideo: l.supportsVideo,
      maxFileBytes: l.groupFileLimit,
      slowMesh: () => r.bluetoothInMesh,
      slowFileBytes: NearbyLink.groupFileBytes,
      sign: _me.sign,
      myBoxKey: base64.encode(_me.publicKey),
      mySignKey: base64.encode(_me.signKey),
      isBanned: info.banned.contains,
      audience: () => [
        for (final n in membersOf(info.id))
          if (!info.banned.contains(n.id)) n.id,
      ],
    );
    chat.session = s;
    s
      ..onMemberSeen = ((id) => _onMemberSeen(chat, id))
      ..peerName = info.name
      ..onIncomingMessage = ((m) => _onIncoming(chat, m))
      ..onReaction = ((m, e, who) => _onReaction(chat, m, e, who))
      ..addListener(() => _onSessionChanged(chat));
    chat.games = GameCenter(
      transport: _GroupGames(this, chat),
      session: s,
      group: true,
      onInvite: (card) => _onIncoming(chat, card),
    );
    s.onGroupGamePacket = (sender, m) => chat.games.receive(sender, m, private: false);
    _groups[info.id] = chat;
    return chat;
  }

  Future<GroupChat> _enter(GroupInfo info, {required bool announce}) async {
    _store.groups[info.id] = info;
    await _store.saveGroups();
    final chat = _newGroup(info)..lastActivity = DateTime.now();
    pendingJoins.remove(info.id);
    _requestedAds.remove(info.id);
    router?.announce();
    if (announce) unawaited(chat.session.announce('join'));
    notifyListeners();
    return chat;
  }

  /// ينشئ جروب جديد (عام / بكلمة سر / بطلب انضمام).
  Future<GroupChat> createGroup({required String name, required GroupMode mode, String? password}) async {
    final info = await GroupInfo.create(name: name, mode: mode, owner: myId, password: password);
    final chat = await _enter(info, announce: false);
    chat.session.addSystem(switch (mode) {
      GroupMode.open => tr.groupCreatedOpen,
      GroupMode.password => tr.groupCreatedPassword,
      GroupMode.ask => tr.groupCreatedAsk,
      GroupMode.secret => tr.groupCreatedSecret,
    });
    return chat;
  }

  /// يدخل جروب عام، أو جروب بكلمة سر. يرجّع الجروب أو رسالة خطأ.
  Future<(GroupChat?, String?)> joinGroup(GroupAd ad, {String? password}) async {
    final existing = _groups[ad.id];
    if (existing != null) return (existing, null);
    if (router == null) return (null, tr.networkNotRunning);
    final Uint8List key;
    switch (ad.mode) {
      case GroupMode.open:
        key = await GroupInfo.openKey(ad.id);
      case GroupMode.password:
        key = await GroupInfo.passwordKey(ad.id, password ?? '');
        if (!await GroupInfo.matches(ad, key)) return (null, tr.wrongPassword);
      case GroupMode.ask:
        return (null, tr.groupNeedsApproval);
      case GroupMode.secret:
        return (null, tr.inviteOnly);
    }
    return (await _enter(await GroupInfo.fromAd(ad, key), announce: true), null);
  }

  /// يبعت طلب انضمام لصاحب الجروب. يرجّع رسالة خطأ أو null.
  Future<String?> requestJoin(GroupAd ad, {String? invitedBy}) async {
    final r = router;
    if (r == null) return tr.networkNotRunning;
    if (!r.reachable(ad.owner)) return tr.ownerOffline;
    pendingJoins.add(ad.id);
    _requestedAds[ad.id] = ad;
    notifyListeners();
    try {
      await r.sendControl(ad.owner, {'t': 'gj', 'g': ad.id, 'by': ?invitedBy});
      return null;
    } catch (_) {
      pendingJoins.remove(ad.id);
      notifyListeners();
      return tr.sendRequestFailed;
    }
  }

  /// أقدر أدعي حد للجروب ده؟ أي عضو — وفي جروب بطلب انضمام الدخول بيحتاج موافقة صاحبه (إلا لو هو اللي دعا).
  bool canInvite(GroupChat g) => g.info.mode != GroupMode.secret || g.iAmAdmin;

  /// يبعت دعوة لـ [peer] يدخل [g] — مقفولة بمفتاح مشترك بيننا، وفيها مفتاح الجروب (يدخل من غير باسورد).
  /// في جروب بطلب انضمام الدعوة من صاحبه = موافقة مقدّماً. يرجّع رسالة خطأ أو null.
  Future<String?> sendInvite(GroupChat g, String peer) async {
    final r = router;
    final node = r?.nodes[peer];
    if (r == null || node == null || !r.reachable(peer)) return tr.ownerOffline;
    if (!canInvite(g) || g.info.banned.contains(peer)) return tr.sendRequestFailed;
    try {
      // الدعوة = موافقة: من صاحب جروب بطلب انضمام، أو من صاحب/مدير جروب سري
      final preApproved = (g.info.mode == GroupMode.ask && g.iAmOwner) || (g.info.mode == GroupMode.secret && g.iAmAdmin);
      if (preApproved && !g.info.members.contains(peer)) {
        g.info
          ..members.add(peer)
          ..bump();
        await _saveGroup(g);
        await _broadcastOp(
          g,
          g.iAmOwner ? g.info.stateOp(withKey: false) : {'op': 'add', 'id': peer, 'rev': g.info.rev},
        );
      }
      final pair = await Box.pairKey(_me.keyPair, node.publicKey, 'wasl/group-invite');
      final body = jsonEncode({
        'ad': g.info.ad.toWire(),
        'k': g.info.mode == GroupMode.password || preApproved ? base64.encode(g.info.key) : null,
        'n': _me.name,
      });
      final sealed = await Box.seal(pair, utf8.encode(body), utf8.encode('wasl/group-invite|${g.id}|$myId|$peer'));
      await r.sendControl(peer, {'t': 'gi', 'g': g.id, 'd': base64.encode(sealed)});
      return null;
    } catch (_) {
      return tr.sendRequestFailed;
    }
  }

  Future<void> _onInvite(String src, String gid, Object? d) async {
    final node = router?.nodes[src];
    if (node == null || d is! String || d.length > 4096 || _store.blocked.contains(src)) return;
    if (_groups.containsKey(gid) || invites.any((i) => i.ad.id == gid)) return;
    // محدش يغرّقني بدعوات: 3 من نفس الشخص و20 في المجموع
    if (invites.where((i) => i.fromId == src).length >= 3 || invites.length >= 20) return;
    try {
      final pair = await Box.pairKey(_me.keyPair, node.publicKey, 'wasl/group-invite');
      final clear = await Box.open(pair, base64.decode(d), utf8.encode('wasl/group-invite|$gid|$src|$myId'));
      if (clear == null) return;
      final m = jsonDecode(utf8.decode(clear));
      if (m is! Map) return;
      final ad = GroupAd.fromWire(m['ad']);
      if (ad == null || ad.id != gid) return;
      // لو الجروب ده معلَن حواليك بصاحب تاني: دعوة مزيفة لجروب حد تاني
      for (final n in router?.nodes.values ?? const <MeshNode>[]) {
        if (n.groups.any((a) => a.id == gid && a.owner != ad.owner)) return;
      }
      final Uint8List? key;
      switch (ad.mode) {
        case GroupMode.open:
          key = await GroupInfo.openKey(gid);
        case GroupMode.password:
          final k = Sign.key(m['k']);
          if (k == null || !await GroupInfo.matches(ad, k)) return;
          key = Uint8List.fromList(k);
        case GroupMode.ask:
          // من صاحب الجروب: فيها المفتاح (موافقة مقدّماً) • من عضو: من غير مفتاح، والقبول = طلب انضمام لصاحبه
          final k = ad.owner == src ? Sign.key(m['k']) : null;
          key = k == null ? null : Uint8List.fromList(k);
        case GroupMode.secret:
          // الدعوة لازم يبقى فيها المفتاح، ومطابق لبصمة الجروب اللي في الدعوة
          final k = Sign.key(m['k']);
          if (k == null || !await GroupInfo.matches(ad, k)) return;
          key = Uint8List.fromList(k);
      }
      if (_groups.containsKey(gid) || invites.any((i) => i.ad.id == gid)) return;
      invites.add(GroupInvite(ad, key, src, node.name));
      notifyListeners();
      if (!_foreground) SystemBridge.notify('request');
    } catch (_) {}
  }

  /// أرد على دعوة: أدخل أو لأ. في جروب بطلب انضمام من غير موافقة مقدّماً بيتبعت طلب لصاحبه
  /// (يرجّع null، و[requestError] فيه الخطأ لو حصل).
  Future<GroupChat?> answerInvite(GroupInvite inv, bool accept) async {
    invites.remove(inv);
    notifyListeners();
    requestError = null;
    if (!accept || _groups.containsKey(inv.ad.id)) return _groups[inv.ad.id];
    final key = inv.key;
    if (key == null) {
      requestError = await requestJoin(inv.ad, invitedBy: inv.fromId);
      return null;
    }
    return _enter(await GroupInfo.fromAd(inv.ad, key), announce: true);
  }

  /// خطأ آخر طلب انضمام اتبعت من دعوة (للواجهة).
  String? requestError;

  void cancelJoinRequest(String groupId) {
    pendingJoins.remove(groupId);
    _requestedAds.remove(groupId);
    notifyListeners();
  }

  /// صاحب الجروب بيرد على طلب انضمام.
  Future<void> answerRequest(JoinRequest req, bool accept) async {
    final g = _groups[req.groupId];
    final r = router;
    if (g == null || r == null) return;
    g.requests.remove(req);
    notifyListeners();
    try {
      final node = r.nodes[req.nodeId];
      if (node == null) return;
      if (!accept) {
        // الرفض كمان مقفول بمفتاح مشترك مع صاحب الطلب (محدش غيري يقدر يرفض باسمي)
        final pair = await Box.pairKey(_me.keyPair, node.publicKey, 'wasl/group-grant');
        final sealed = await Box.seal(pair, utf8.encode('no'), utf8.encode('wasl/reject|${g.id}|${req.nodeId}'));
        await r.sendControl(req.nodeId, {'t': 'gr', 'g': g.id, 'd': base64.encode(sealed)});
        return;
      }
      // الموافقة على حد كان متشال = رجّعناه
      g.info
        ..banned.remove(req.nodeId)
        ..members.add(req.nodeId)
        ..bump();
      await _saveGroup(g);
      // مفتاح الجروب بيتسلّم مشفّر للشخص ده بس
      final pair = await Box.pairKey(_me.keyPair, node.publicKey, 'wasl/group-grant');
      final sealed = await Box.seal(pair, g.info.key, utf8.encode('wasl/grant|${g.id}|${req.nodeId}'));
      await r.sendControl(req.nodeId, {'t': 'gk', 'g': g.id, 'd': base64.encode(sealed)});
      await _broadcastOp(g, g.info.stateOp(withKey: false));
    } catch (_) {}
  }

  // ---------------- إدارة الجروب ----------------

  Future<void> _saveGroup(GroupChat g) async {
    _store.groups[g.id] = g.info;
    await _store.saveGroups();
    router?.announce();
    notifyListeners();
  }

  /// أمر إدارة لعضو واحد، مقفول بمفتاح مشترك بيني وبينه (محدش يقدر يزوّره).
  Future<void> _sendOp(GroupChat g, String to, Map<String, dynamic> op) async {
    final r = router;
    final node = r?.nodes[to];
    if (r == null || node == null || to == myId) return;
    final sealed = await GroupOps.seal(
      me: _me.keyPair,
      myId: myId,
      peerKey: node.publicKey,
      peerId: to,
      groupId: g.id,
      op: {...op, 'n': GroupOps.nextNumber()},
    );
    await r.sendControl(to, {'t': 'ga', 'g': g.id, 'd': sealed});
  }

  /// نفس الأمر لكل الأعضاء اللي واصلين لهم (+ [also]).
  Future<void> _broadcastOp(GroupChat g, Map<String, dynamic> op, {Iterable<String> also = const []}) => Future.wait([
        for (final id in {...g.members.map((n) => n.id), ...also})
          _sendOp(g, id, op).catchError((Object _) {}),
      ]);

  String _nameOf(String id) => id == myId ? tr.youName : (nameOf(id) ?? tr.member);

  /// يشيل عضو من الجروب. يرجّع رسالة خطأ أو null.
  ///
  /// • بطلب انضمام: المفتاح بيتغير ويتسلّم للباقيين، فاللي اتشال ميقدرش يقرا الجديد.
  /// • عام / بكلمة سر: اللي اتشال لسه يقدر يوصل للمفتاح، فالإزالة حظر بتطبّقه التطبيقات.
  Future<String?> kickMember(GroupChat g, String id) async {
    final info = g.info;
    if (!info.canKick(myId, id)) return tr.notAllowed;
    if (!g.session.canSend) return tr.noConnectionNow;
    final name = _nameOf(id);
    info
      ..banned.add(id)
      ..admins.remove(id)
      ..members.remove(id)
      ..bump();
    await _broadcastOp(g, {'op': 'kick', 'id': id, 'rev': info.rev}, also: [id]);
    if (info.mode.rotates) {
      await info.rotateKey();
      g.session.updateKey(info.key);
      final key = base64.encode(info.key);
      await Future.wait([
        for (final m in {info.owner, ...info.admins, ...info.members})
          if (!info.banned.contains(m))
            _sendOp(g, m, {'op': 'key', 'key': key, 'kr': info.keyRev, 'rev': info.rev}).catchError((Object _) {}),
      ]);
    }
    g.session.addSystem(tr.youKicked(name));
    await _saveGroup(g);
    return null;
  }

  /// يرجّع عضو اتشال قبل كده.
  Future<void> unbanMember(GroupChat g, String id) async {
    final info = g.info;
    if (!g.iAmAdmin || !info.banned.remove(id)) return;
    info.bump();
    await _broadcastOp(g, {'op': 'unban', 'id': id, 'rev': info.rev});
    await _saveGroup(g);
  }

  /// صاحب الجروب بيعيّن مدير أو يشيله.
  Future<String?> setAdmin(GroupChat g, String id, bool admin) async {
    final info = g.info;
    if (!g.iAmOwner || id == myId || info.banned.contains(id)) return tr.ownerOnly;
    if (admin && info.admins.length >= GroupInfo.maxAdmins) return tr.maxAdmins;
    if (!(admin ? info.admins.add(id) : info.admins.remove(id))) return null;
    info.bump();
    await _broadcastOp(g, {'op': 'admin', 'id': id, 'on': admin, 'rev': info.rev});
    g.session.addSystem(admin ? tr.youMadeAdmin(_nameOf(id)) : tr.youRemovedAdmin(_nameOf(id)));
    await _saveGroup(g);
    return null;
  }

  /// صاحب الجروب أو مدير بيغيّر اسم الجروب.
  Future<String?> renameGroup(GroupChat g, String name) async {
    final clean = Profile.cleanName(name);
    if (!g.iAmAdmin) return tr.adminsOnlyRename;
    if (clean.length < 2) return tr.groupNameNeeded;
    if (clean == g.info.name) return null;
    g.info
      ..name = clean
      ..bump();
    g.session.peerName = clean;
    await _broadcastOp(g, {'op': 'name', 'name': clean, 'rev': g.info.rev});
    g.session.addSystem(tr.youRenamed(clean));
    await _saveGroup(g);
    return null;
  }

  /// أقدر أمسح الرسالة دي عند الكل؟ (رسالتي، أو أنا مدير)
  bool canDeleteForAll(Conversation c, ChatMessage m) {
    if (m.kind == MessageKind.mine) return true;
    final sender = m.senderId;
    return c is GroupChat && sender != null && c.info.canDelete(myId, sender);
  }

  /// حذف رسالة عند الكل: رسالتي عادي، ورسالة عضو تاني لو أنا مدير.
  Future<void> deleteForAll(Conversation c, ChatMessage m) async {
    final sender = m.senderId;
    if (m.kind == MessageKind.mine || c is! GroupChat || sender == null) {
      await c.session.deleteForEveryone(m);
      return;
    }
    if (!c.info.canDelete(myId, sender)) return;
    c.session.removeByModerator(m.id, sender);
    await _broadcastOp(c, {'op': 'del', 'mid': m.id, 'sid': sender, 'rev': c.info.rev});
  }

  /// صاحب جروب بطلب انضمام بيسجّل الأعضاء اللي بيبعتوا (معاهم المفتاح الحالي)،
  /// عشان المفتاح الجديد يتسلّم لهم بعد إزالة حد.
  void _onMemberSeen(GroupChat g, String id) {
    final info = g.info;
    if (!g.iAmOwner || !info.mode.rotates || info.members.length >= GroupInfo.maxMembers) return;
    if (info.banned.contains(id) || !info.members.add(id)) return;
    info.bump();
    _saveGroup(g);
  }

  bool _syncDue(String key, Duration every) {
    final last = _syncedAt[key];
    final now = DateTime.now();
    if (last != null && now.difference(last) < every) return false;
    _syncedAt[key] = now;
    return true;
  }

  /// المدير بيظبّط الأعضاء: اللي حالته قديمة ياخد الحالة، واللي متشال ولسه موجود يتبلّغ تاني.
  void _syncGroups() {
    final r = router;
    if (r == null) return;
    for (final g in _groups.values) {
      if (!g.iAmAdmin) continue;
      final info = g.info;
      final mine = info.digest;
      for (final n in r.nodes.values) {
        final ad = _adDigest(n, g);
        if (ad == null) continue;
        if (info.banned.contains(n.id)) {
          if (_syncDue('k|${g.id}|${n.id}', const Duration(seconds: 20))) {
            _sendOp(g, n.id, {'op': 'kick', 'id': n.id, 'rev': info.rev}).catchError((Object _) {});
          }
        } else if (ad.$2 != null && ad.$2 != mine) {
          if (_syncDue('s|${g.id}|${n.id}', const Duration(seconds: 12))) {
            final trusted = n.id == info.owner || info.admins.contains(n.id) || info.members.contains(n.id);
            _sendOp(g, n.id, info.stateOp(withKey: trusted)).catchError((Object _) {});
          }
        }
      }
    }
  }

  /// أمر إدارة اتطبّق: نحدّث الجلسة والشاشة.
  Future<void> _afterEffect(GroupChat g, String from, GroupEffect e) async {
    final info = g.info;
    if (e.keyChanged) g.session.updateKey(info.key);
    final by = _nameOf(from);
    final who = e.target == null ? '' : _nameOf(e.target!);
    switch (e.kind) {
      case GroupEffectKind.removedMe:
        await _dropGroup(g);
        _notices.add(tr.removedFromGroupNotice(info.name));
        return;
      case GroupEffectKind.kicked:
        g.session.addSystem(tr.byKicked(by, who));
      case GroupEffectKind.unbanned || GroupEffectKind.added:
        break;
      case GroupEffectKind.promoted:
        g.session.addSystem(e.target == myId ? tr.youBecameAdmin : tr.becameAdmin(who));
      case GroupEffectKind.demoted:
        g.session.addSystem(e.target == myId ? tr.youNoLongerAdmin : tr.noLongerAdmin(who));
      case GroupEffectKind.renamed:
        g.session.peerName = info.name;
        g.session.addSystem(tr.byRenamed(by, info.name));
      case GroupEffectKind.deleted:
        g.session.removeByModerator(e.messageId!, e.target!);
      case GroupEffectKind.rekeyed:
        break;
      case GroupEffectKind.synced:
        g.session.peerName = info.name;
    }
    await _saveGroup(g);
  }

  /// يشيل الجروب من عندي من غير ما يعلن (اتشلت منه).
  Future<void> _dropGroup(GroupChat g) async {
    _groups.remove(g.id);
    _store.groups.remove(g.id);
    await _store.saveGroups();
    await _store.deleteChat(g.id);
    _visibleStack.remove(g);
    _forgetPrefs(g.id);
    SystemBridge.cancelNotification(g.id);
    g._dispose();
    router?.announce();
    notifyListeners();
  }

  /// الخروج من جروب (ورسايله بتتمسح من الجهاز).
  Future<void> leaveGroup(GroupChat g) async {
    await g.session.announce('leave');
    await _dropGroup(g);
  }

  void _onGroup(String groupId, String src, String body) {
    if (_store.blocked.contains(src)) return;
    _groups[groupId]?.session.receive(src, body);
  }

  Future<void> _onControl(String src, Map<String, dynamic> m) async {
    if (_store.blocked.contains(src)) return;
    final r = router;
    if (r == null) return;
    final gid = '${m['g'] ?? ''}';
    switch (m['t']) {
      case 'av?':
        final h = _me.avatarHash;
        if (h == null || m['h'] != h) return;
        final bytes = await Avatars.read(h);
        if (bytes != null) {
          r.sendControl(src, {'t': 'av', 'h': h, 'd': base64.encode(bytes)}).catchError((Object _) {});
        }
      case 'av':
        final d = m['d'];
        if (d is! String || d.length > Avatars.maxBytes * 2) return;
        try {
          final hash = await Avatars.store(base64.decode(d));
          if (hash != null && hash == m['h']) notifyListeners();
        } catch (_) {}
      case 'gi':
        await _onInvite(src, gid, m['d']);
      case 'gj':
        // حد عايز يدخل جروب أنا صاحبه
        final g = _groups[gid];
        final node = r.nodes[src];
        if (g == null || !g.iAmOwner || node == null) return;
        if (g.info.mode != GroupMode.ask) return;
        if (g.requests.any((q) => q.nodeId == src)) return;
        // جه بدعوة من عضو؟ بنبيّن اسمه لو فعلاً عضو في الجروب
        final by = m['by'];
        final inviter = by is String && MeshRouter.isId(by) && membersOf(gid).any((n) => n.id == by)
            ? (_directs[by]?.title ?? r.nodes[by]?.name)
            : null;
        g.requests.add(JoinRequest(gid, src, node.name, node.color, node.avatar, node.cartoon, invitedBy: inviter));
        notifyListeners();
        if (!_foreground) SystemBridge.notify('request');
      case 'ga':
        // أمر إدارة جروب: لازم يتفك بمفتاح مشترك بيني وبين اللي بعته، وهو يكون مدير
        final g = _groups[gid];
        final node = r.nodes[src];
        if (g == null || node == null) return;
        final op = await GroupOps.open(
          me: _me.keyPair,
          myId: myId,
          peerKey: node.publicKey,
          peerId: src,
          groupId: gid,
          sealed: m['d'],
        );
        if (op == null || _groups[gid] != g) return;
        final effect = await g.info.apply(src, op, myId: myId);
        if (effect != null) await _afterEffect(g, src, effect);
      case 'mb' || 'mbd':
        await mail?.receive(src, m);
      case 'gm':
        // رسالة لعبة سرية (دور، صوت، إجابة) مقفولة بمفتاح مشترك بيني وبين اللي بعتها
        final g = _groups[gid];
        final node = r.nodes[src];
        final d = m['d'];
        if (g == null || node == null || d is! String || d.length > 96 * 1024) return;
        // اللي اتشال من الجروب ميلعبش فيه
        if (g.info.banned.contains(src)) return;
        try {
          final key = await _gameKey(src, node.publicKey);
          final clear = await Box.open(key, base64.decode(d), utf8.encode('wasl/game|$gid|$src|$myId'));
          if (clear == null || _groups[gid] != g) return;
          final msg = jsonDecode(utf8.decode(clear));
          if (msg is Map<String, dynamic>) g.games.receive(src, msg, private: true);
        } catch (_) {}
      case 'gk':
        final ad = _requestedAds[gid];
        final node = r.nodes[src];
        final d = m['d'];
        if (ad == null || node == null || ad.owner != src || d is! String || !pendingJoins.contains(gid)) return;
        try {
          final pair = await Box.pairKey(_me.keyPair, node.publicKey, 'wasl/group-grant');
          final key = await Box.open(pair, base64.decode(d), utf8.encode('wasl/grant|$gid|$myId'));
          // المفتاح متأكدين منه لأنه مقفول بمفتاح مشترك مع صاحب الجروب نفسه
          // (الإعلان اللي شفناه ممكن يكون من عضو لسه معاه مفتاح قديم)
          if (key == null || key.length != 32) return;
          await _enter(await GroupInfo.fromAd(ad, Uint8List.fromList(key)), announce: true);
          _joinResults.add((ad, true));
        } catch (_) {}
      case 'gr':
        final ad = _requestedAds[gid];
        final node = r.nodes[src];
        final d = m['d'];
        if (ad == null || node == null || ad.owner != src || d is! String || d.length > 256) return;
        try {
          final pair = await Box.pairKey(_me.keyPair, node.publicKey, 'wasl/group-grant');
          final ok = await Box.open(pair, base64.decode(d), utf8.encode('wasl/reject|$gid|$myId'));
          if (ok == null) return;
        } catch (_) {
          return;
        }
        if (!pendingJoins.contains(gid)) return;
        pendingJoins.remove(gid);
        _requestedAds.remove(gid);
        notifyListeners();
        _joinResults.add((ad, false));
    }
  }

  // ---------------- الاستغاثة ----------------

  /// استغاثتي (null = مش شغالة). بتتبعت مع "أنا موجود" لحد ما أوقفها أو الشبكة تقف.
  SosSignal? mySos;

  /// اللي استغاثتهم وصلتنا ونبّهنا عليها (عشان منكررش التنبيه كل إعلان).
  final Map<String, SosSignal> _sosAlerted = {};

  /// استغاثات اتقفلت من الشاشة ("تمام") — بترجع لو الشخص غيّر نصها.
  final Map<String, SosSignal> sosDismissed = {};

  Future<void> setSos(String text) async {
    final t = text.replaceAll(RegExp(r'[\u0000-\u001f]'), ' ').trim();
    mySos = SosSignal(t.length > SosSignal.maxLength ? t.substring(0, SosSignal.maxLength) : t);
    router?.announce();
    notifyListeners();
  }

  void stopSos() {
    if (mySos == null) return;
    mySos = null;
    router?.announce();
    notifyListeners();
  }

  /// الناس اللي باعتين استغاثة دلوقتي (الأقرب الأول، ومن غير المحظورين).
  List<MeshNode> get sosNodes {
    final list = [
      for (final n in router?.nodes.values ?? const <MeshNode>[])
        if (n.sos != null && !_store.blocked.contains(n.id)) n,
    ]..sort((a, b) => a.hops.compareTo(b.hops));
    return list.take(8).toList();
  }

  void dismissSos(MeshNode n) {
    final s = n.sos;
    if (s == null) return;
    sosDismissed[n.id] = s;
    notifyListeners();
  }

  /// استغاثة جديدة: تنبيه (من غير اسم ولا نص — شاشة القفل ممكن حد تاني يشوفها).
  void _checkSos() {
    final active = {for (final n in sosNodes) n.id: n.sos!};
    _sosAlerted.removeWhere((id, _) => !active.containsKey(id));
    sosDismissed.removeWhere((id, s) => active[id] != s);
    var fresh = false;
    for (final e in active.entries) {
      if (_sosAlerted[e.key] == e.value) continue;
      _sosAlerted[e.key] = e.value;
      fresh = true;
    }
    if (fresh) SystemBridge.notify('sos');
  }

  // ---------------- الأكواد السرية بدل المعرّفات ----------------

  Timer? _tagsTimer;
  final Map<String, (String, List<int>)> _routeKeys = {};

  void _startRouteTags(MeshRouter r) {
    r.tags = RouteTags(
      myId: myId,
      pairKey: (peer) async {
        final key = router?.nodes[peer]?.publicKey ?? _directs[peer]?.publicKey;
        if (key == null) return null;
        final b64 = base64.encode(key);
        final cached = _routeKeys[peer];
        if (cached != null && cached.$1 == b64) return cached.$2;
        final k = await Box.pairKey(_me.keyPair, key, 'wasl/route/v1');
        _routeKeys[peer] = (b64, k);
        return k;
      },
    );
    r.onRoutesChanged = _refreshTags;
    _tagsTimer = Timer.periodic(const Duration(seconds: 30), (_) => _refreshTags());
  }

  void _refreshTags() {
    final r = router;
    final t = r?.tags;
    if (r == null || t == null) return;
    t.refresh([for (final n in r.nodes.values) if (n.privateRoutes) n.id]).catchError((Object _) {});
  }

  // ---------------- الرسالة تستنى صاحبها ----------------

  /// "الرسالة تستنى صاحبها" (شوف MailService). بتتعمل مع الشبكة وبتتقفل معاها.
  MailService? mail;
  Timer? _mailTimer;
  Timer? _mailTick;

  /// فقاعات رسايلي المستنية: رقم الرسالة ← الفقاعة.
  final Map<String, ChatMessage> _queuedBubbles = {};

  /// ينفع أبعت لـ [c] رسالة تستنى؟ (مش موجود، ومعايا مفتاحه، ومش محظور)
  bool canQueueFor(DirectChat c) => c.publicKey != null && !c.online && !c.blocked && mail != null;

  void _startMail(MeshRouter r) {
    mail = MailService(
      router: r,
      me: _me.keyPair,
      myKey: _me.publicKey,
      mySignKey: _me.signKey,
      myId: myId,
      myName: _me.name,
      keyOf: (id) => _directs[id]?.publicKey ?? r.nodes[id]?.publicKey,
      onMail: _onMailArrived,
      accept: (id) => AppSettings.instance.mailFromAnyone || (_directs[id] != null && isKnown(_directs[id]!)),
      onDelivered: (peer, id) {
        _saveOutbox();
        final msg = _queuedBubbles.remove(id);
        if (msg == null) return;
        msg.status = MessageStatus.delivered;
        final c = _directs[peer];
        if (c == null) return;
        c.session.notifyListeners();
        _schedulePersist(c);
      },
      isBlocked: _store.blocked.contains,
    );
    _mailTick = Timer.periodic(const Duration(seconds: 15), (_) => mail?.flush());
  }

  /// بنرجّع الرسايل اللي كانت مستنية في المحادثات المحفوظة (بعد ما التطبيق اتقفل).
  Future<void> _restoreOutbox() async {
    final m = mail;
    if (m == null) return;
    final saved = await _store.loadOutbox();
    if (mail != m) return;
    for (final e in saved.entries) {
      final envs = [
        for (final raw in e.value)
          ?Envelope.fromWire(raw),
      ];
      if (envs.isEmpty) continue;
      m.outbox.putIfAbsent(e.key, () => []).addAll(envs);
    }
    // نربط الفقاعات بظروفها؛ فقاعة ملهاش ظرف (اتمسح) بتبقى "متبعتتش"
    for (final c in _directs.values) {
      final ids = {for (final env in m.outbox[c.peerId] ?? const <Envelope>[]) env.id};
      var changed = false;
      for (final msg in c.session.messages) {
        if (msg.status != MessageStatus.queued || !msg.id.startsWith('mb-')) continue;
        final id = msg.id.substring(3);
        if (ids.contains(id)) {
          _queuedBubbles[id] = msg;
        } else {
          msg.status = MessageStatus.failed;
          changed = true;
        }
      }
      if (changed) c.session.notifyListeners();
    }
    m.flush();
  }

  /// بنكتب الرسايل المستنية بتاعة المحادثات المحفوظة بس (الباقي بيعيش في الذاكرة).
  void _saveOutbox() {
    final m = mail;
    if (m == null) return;
    _store.saveOutbox({
      for (final e in m.outbox.entries)
        if (_directs[e.key]?.saved ?? false) e.key: [for (final env in e.value) env.toWire()],
    });
  }

  Future<void> _sendOffline(DirectChat c, String text) async {
    final key = c.publicKey;
    final m = mail;
    if (key == null || m == null || !canQueueFor(c)) return;
    final id = await m.send(c.peerId, key, text);
    final bubble = ChatMessage(id: 'mb-$id', text: text.trim(), kind: MessageKind.mine, status: MessageStatus.queued);
    _queuedBubbles[id] = bubble;
    c.session.messages.add(bubble);
    c.active = true;
    c.lastActivity = DateTime.now();
    c.session.notifyListeners();
    _saveOutbox();
  }

  /// بنحاول نسلّم بعد لحظة (التغييرات في الشبكة بتيجي ورا بعض).
  void _mailSoon() {
    if (_mailTimer?.isActive ?? false) return;
    _mailTimer = Timer(const Duration(milliseconds: 600), () => mail?.flush());
  }

  void _onMailArrived(MailMessage m) {
    final from = m.from, senderKey = m.senderKey, signKey = m.signKey;
    var chat = _directs[from];
    if (chat == null) {
      final node = router?.nodes[from];
      chat = _newDirect(
        from,
        senderKey,
        node?.name ?? (m.name.isEmpty ? tr.personNearby : m.name),
        node?.color ?? 0,
        node?.avatar,
        node?.cartoon,
        signKey: signKey,
      );
    }
    chat.publicKey ??= senderKey;
    chat.signKey ??= signKey;
    final msg = ChatMessage(id: 'mb-${m.id}', text: m.text, kind: MessageKind.theirs, time: m.sentAt);
    chat.session.messages.add(msg);
    chat.lastActivity = DateTime.now();
    chat.session.notifyListeners();
    _onIncoming(chat, msg);
  }

  // ---------------- الألعاب ----------------

  /// مفاتيح مشتركة للرسايل السرية في ألعاب الجروبات (بتتحسب مرة لكل شخص).
  final Map<String, Future<Uint8List>> _gameKeys = {};

  Future<Uint8List> _gameKey(String peerId, Uint8List peerKey) =>
      _gameKeys.putIfAbsent('$peerId|${base64.encode(peerKey)}', () => Box.pairKey(_me.keyPair, peerKey, 'wasl/game'));

  /// رسالة لعبة لعضو واحد في الجروب، مقفولة بمفتاح بيني وبينه (محدش غيره يقراها ولا يزوّرها).
  Future<void> _sendGamePrivate(GroupChat g, String to, Map<String, dynamic> m) async {
    final r = router;
    final node = r?.nodes[to];
    if (r == null || node == null || to == myId) return;
    final key = await _gameKey(to, node.publicKey);
    final sealed = await Box.seal(key, utf8.encode(jsonEncode(m)), utf8.encode('wasl/game|${g.id}|$myId|$to'));
    await r.sendControl(to, {'t': 'gm', 'g': g.id, 'd': base64.encode(sealed)});
  }

  // ---------------- الرسايل والإشعارات ----------------

  /// شاشة محادثة اتفتحت قدام المستخدم.
  void setVisible(Conversation c) {
    _visibleStack.add(c);
    _syncViewing();
    markRead(c);
  }

  /// شاشة المحادثة دي اتقفلت (اللي تحتها — لو فيه — بترجع هي الظاهرة).
  void clearVisible(Conversation c) {
    final i = _visibleStack.lastIndexOf(c);
    if (i >= 0) _visibleStack.removeAt(i);
    _syncViewing();
    final v = _visible;
    if (v != null) markRead(v);
  }

  void _syncViewing() {
    final v = _visible;
    for (final c in [..._directs.values, ..._groups.values]) {
      c.session.viewing = identical(c, v) && _foreground;
    }
  }

  void markRead(Conversation c) {
    if (_foreground) c.session.markSeen();
    SystemBridge.cancelNotification(c.id);
    if (c.unread == 0) return;
    c.unread = 0;
    _schedulePersist(c);
    notifyListeners();
  }

  void _onIncoming(Conversation c, ChatMessage m) {
    if (c is DirectChat) c.active = true;
    if (identical(_visible, c) && _foreground) {
      c.session.markSeen();
      return;
    }
    c.unread++;
    notifyListeners();
    // المكتومة مبتبعتش إشعار — إلا لو حد عملّي منشن
    if (c.muted && !m.mentionsMe) return;
    // أنا في القوايم: العدّاد كفاية. في الخلفية أو جوه محادثة تانية: إشعار
    if (_foreground && _visible == null) return;
    final text = ChatSession.previewOf(m);
    _notify(c, m.mentionsMe ? tr.mentionedYou(text) : text, sender: c.isGroup ? m.sender : null);
  }

  /// حد اتفاعل على رسالة ليّا.
  void _onReaction(Conversation c, ChatMessage m, String emoji, String? who) {
    if ((identical(_visible, c) && _foreground) || c.muted) return;
    if (_foreground && _visible == null) return;
    _notify(c, tr.reactedOn(emoji, ChatSession.previewOf(m)), sender: c.isGroup ? who : null);
  }

  /// إشعار رسالة. لو قفل التطبيق متفعّل: من غير اسم ولا محتوى.
  Future<void> _notify(Conversation c, String text, {String? sender}) async {
    if (AppSettings.instance.lockEnabled) {
      await SystemBridge.notify('message');
      return;
    }
    Uint8List? avatar;
    final hash = c.avatar;
    if (hash != null) avatar = await Avatars.read(hash);
    avatar ??= await AvatarRender.png(name: c.title, color: c.color, cartoon: c.cartoon, group: c.isGroup);
    await SystemBridge.notifyMessage(
      chatId: c.id,
      title: c.title,
      text: text,
      sender: sender,
      group: c.isGroup,
      avatar: avatar,
    );
  }

  Conversation? _conversation(String id) => _directs[id] ?? _groups[id];

  /// المستخدم ضغط على إشعار محادثة: نفتحها (بعد القفل لو التطبيق مقفول).
  void openFromNotification(String id) {
    final c = _conversation(id);
    if (c == null) return;
    if (isLocked() || onOpenConversation == null) {
      _pendingOpen = id;
      return;
    }
    _pendingOpen = null;
    if (identical(_visible, c)) return;
    onOpenConversation!(c);
  }

  /// رد سريع من الإشعار.
  void _replyFromNotification(String id, String text) {
    final c = _conversation(id);
    if (c == null || text.trim().isEmpty || isLocked()) return;
    if (c is DirectChat && !c.session.canSend) c.connect();
    c.session.send(text);
    _readFromNotification(id);
  }

  /// "تمت القراءة" من الإشعار.
  void _readFromNotification(String id) {
    final c = _conversation(id);
    if (c == null || isLocked()) return;
    c.session.markSeen();
    if (c.unread == 0) return;
    c.unread = 0;
    _schedulePersist(c);
    notifyListeners();
  }

  void _onSessionChanged(Conversation c) {
    final count = c.session.messages.length;
    if (count != c._lastCount) {
      c._lastCount = count;
      if (c.lastMessage != null) c.lastActivity = DateTime.now();
    }
    if (c is DirectChat && c.session.state == SessionState.ready) c._attempts = 0;
    _schedulePersist(c);
    notifyListeners();
  }

  /// متحكم المكالمات للمحادثة دي (بيتعمل أول مرة بس).
  CallController? ensureCall(DirectChat chat) {
    if (!chat.canCall) return null;
    return chat.call ??= CallController(chat.session)..onIncoming = () => _onIncomingCall(chat);
  }

  void _onIncomingCall(DirectChat chat) {
    _callChat = chat;
    if (!_foreground) {
      _pendingCallScreen = true;
      SystemBridge.notify('call');
      return;
    }
    showCallScreen(chat);
  }

  /// يفتح شاشة المكالمة الشغالة مع الشخص ده.
  void showCallScreen(DirectChat chat) {
    final call = chat.call;
    final nav = rootNavigatorKey.currentState;
    if (call == null || nav == null || !call.busy) return;
    _callChat = chat;
    if (isLocked()) {
      _pendingCallScreen = true;
      return;
    }
    _pendingCallScreen = false;
    CallScreen.show(nav, call, chat.title);
  }

  /// القفل اتفتح: لو فيه مكالمة بترن نروحلها، ولو جايين من إشعار نفتح محادثته.
  void afterUnlock() {
    final open = _pendingOpen;
    if (open != null) openFromNotification(open);
    final chat = _callChat;
    if (chat != null && (chat.call?.busy ?? false)) {
      showCallScreen(chat);
    } else {
      _pendingCallScreen = false;
    }
  }

  bool get hasActiveCall => _callChat?.call?.busy ?? false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached && router != null) {
      for (final c in _directs.values) {
        c.session.detach();
      }
    }
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    final v = _visible;
    _syncViewing();
    if (fg) {
      SystemBridge.clearNotifications();
      if (v != null) markRead(v);
      if (_pendingCallScreen && _callChat != null) showCallScreen(_callChat!);
    } else {
      // رايح الخلفية: نكتب أي حاجة لسه متكتبتش
      for (final c in [..._directs.values, ..._groups.values]) {
        if (c._saveTimer?.isActive ?? false) {
          c._saveTimer!.cancel();
          _persist(c);
        }
      }
    }
  }

  // ---------------- الحفظ على الجهاز ----------------

  Future<void> _loadSaved(Conversation c) async {
    final messages = await _store.loadMessages(c.id);
    c.session.messages.addAll(messages);
    c._lastCount = c.session.messages.length;
    if (c.saved) {
      c.session
        ..keepMedia = true
        ..fixedMediaDir = _store.mediaDir(c.id);
    }
  }

  void _schedulePersist(Conversation c) {
    if (!c.saved && !_store.index.containsKey(c.id)) return;
    c._saveTimer?.cancel();
    c._saveTimer = Timer(const Duration(milliseconds: 900), () => _persist(c));
  }

  Future<void> _persist(Conversation c) async {
    if (!c.saved) return;
    c.session
      ..keepMedia = true
      ..fixedMediaDir = _store.mediaDir(c.id);
    await _adoptMedia(c);
    _store.index[c.id] = StoredChat(
      id: c.id,
      isGroup: c.isGroup,
      name: c.title,
      color: c.color,
      avatar: c.avatar,
      cartoon: c.cartoon,
      publicKey: c is DirectChat && c.publicKey != null ? base64.encode(c.publicKey!) : null,
      signKey: c is DirectChat && c.signKey != null ? base64.encode(c.signKey!) : null,
      saveOverride: c.saveOverride,
      unread: c.unread,
      verifiedKey: c.session.verifiedPeerKey,
      lastActivity: c.lastActivity.millisecondsSinceEpoch,
    );
    await _store.saveMessages(c.id, c.session.messages);
    await _store.saveIndex();
  }

  /// ملفات المحادثة المحفوظة بتتنقل لفولدر ثابت (المؤقت بيتمسح).
  Future<void> _adoptMedia(Conversation c) async {
    final dir = _store.mediaDir(c.id);
    for (final m in c.session.messages.toList()) {
      final media = m.media;
      final path = media?.path;
      if (media == null || path == null || !media.ready || m.transferring) continue;
      if (path.startsWith(dir.path)) continue;
      try {
        final src = File(path);
        if (!await src.exists()) continue;
        await dir.create(recursive: true);
        final dot = path.lastIndexOf('.');
        final ext = dot > path.lastIndexOf('/') ? path.substring(dot) : '';
        final dst = '${dir.path}/${Kdf.hex(Kdf.randomBytes(8))}$ext';
        if (m.kind == MessageKind.theirs) {
          try {
            await src.rename(dst);
          } catch (_) {
            await src.copy(dst);
            await ChatSession.deleteQuietly(src);
          }
          media.path = dst;
        } else if (media.size <= 64 * 1024 * 1024) {
          // ملفاتي: نسخة (الأصل في المعرض بيفضل زي ما هو)
          await src.copy(dst);
          media.path = dst;
        }
      } catch (_) {}
    }
  }

  /// يشيل المحادثة من التخزين، وملفاتها ترجع مؤقتة (تتمسح مع قفل التطبيق).
  Future<void> _unpersist(Conversation c) async {
    c._saveTimer?.cancel();
    c.session
      ..keepMedia = false
      ..fixedMediaDir = null;
    final dir = _store.mediaDir(c.id);
    try {
      if (await dir.exists()) {
        final tmp = await c.session.mediaDirectory();
        for (final m in c.session.messages) {
          final media = m.media;
          final path = media?.path;
          if (media == null || path == null || !path.startsWith(dir.path)) continue;
          final dst = '${tmp.path}/${path.split('/').last}';
          try {
            await File(path).rename(dst);
          } catch (_) {
            await File(path).copy(dst);
          }
          media.path = dst;
        }
      }
    } catch (_) {}
    await _store.deleteChat(c.id);
  }

  /// المستخدم بيختار يحفظ المحادثة دي أو يلغي حفظها.
  Future<void> setSaved(Conversation c, bool save) async {
    c.saveOverride = save == AppSettings.instance.saveChats ? null : save;
    if (c.saved) {
      await _persist(c);
    } else {
      await _unpersist(c);
    }
    notifyListeners();
  }

  void _onSettingsChanged() {
    if (router == null) {
      _purgeUnsaved();
      return;
    }
    for (final c in [..._directs.values, ..._groups.values]) {
      final stored = _store.index.containsKey(c.id);
      if (c.saved && !stored) {
        _persist(c);
      } else if (!c.saved && stored) {
        _unpersist(c);
      }
    }
  }

  /// الشبكة مقفولة والمستخدم قفل "حفظ المحادثات": نمسح اللي كان محفوظ بسبب الإعداد العام.
  Future<void> _purgeUnsaved() async {
    if (ProfileStore.instance.current == null) return;
    await _store.load();
    if (AppSettings.instance.saveChats) return;
    for (final c in _store.index.values.toList()) {
      if (c.saveOverride != true) await _store.deleteChat(c.id);
    }
  }

  /// يمسح كل المحادثات والرسايل من الموبايل (الجروبات اللي إنت فيها بتفضل، من غير رسايلها).
  Future<void> wipeAll() async {
    await _store.load();
    for (final c in _directs.values.toList()) {
      await c.session.detach();
      c._dispose();
    }
    _directs.clear();
    for (final g in _groups.values) {
      g._saveTimer?.cancel();
      g.session.clearMessages();
      g
        ..unread = 0
        ..saveOverride = null;
    }
    _visibleStack.clear();
    for (final id in _store.index.keys.toList()) {
      await _store.deleteChat(id);
    }
    notifyListeners();
  }

  /// اسم شخص من معرّفه (لو نعرفه).
  String? nameOf(String id) => router?.nodes[id]?.name ?? _directs[id]?.title ?? _store.index[id]?.name;

  List<String> get blockedIds => _store.blocked.toList();

  void _onProfileChanged() {
    final r = router;
    if (r == null) return;
    for (final c in [..._directs.values, ..._groups.values]) {
      c.session.myName = _me.name;
    }
    r.announce();
  }

  /// يمسح رسايل المحادثة (من الشاشة ومن التخزين).
  Future<void> clearMessages(Conversation c) async {
    c.session.clearMessages();
    c.unread = 0;
    if (_store.index.containsKey(c.id)) await _persist(c);
    notifyListeners();
  }

  /// يمسح محادثة خاصة خالص.
  Future<void> deleteDirect(DirectChat c) async {
    await c.session.detach();
    _directs.remove(c.id);
    _visibleStack.remove(c);
    _forgetPrefs(c.id);
    SystemBridge.cancelNotification(c.id);
    c._dispose();
    await _store.deleteChat(c.id);
    notifyListeners();
  }

  Future<void> setBlocked(String peerId, bool blocked) async {
    if (blocked) {
      _store.blocked.add(peerId);
      await _directs[peerId]?.session.detach();
    } else {
      _store.blocked.remove(peerId);
    }
    await _store.saveBlocked();
    notifyListeners();
  }

  bool isBlocked(String peerId) => _store.blocked.contains(peerId);

  /// ملفات مؤقتة من تشغيل قبل كده.
  static Future<void> cleanLeftovers() async {
    try {
      await ChatStore.cleanTemp(await getTemporaryDirectory());
    } catch (_) {}
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    AppSettings.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }
}

/// الألعاب في الشات الخاص: كل حاجة بتعدّي على القناة المشفرة مع الشخص.
class _DirectGames implements GameTransport {
  _DirectGames(this.hub, this.chat);
  final ChatHub hub;
  final DirectChat chat;

  @override
  String get myId => hub.myId;

  @override
  String get myName => hub._me.name;

  @override
  bool get online => chat.session.canSend;

  @override
  Future<void> sendAll(Map<String, dynamic> m) => chat.session.sendGame(m);

  @override
  Future<void> sendTo(String id, Map<String, dynamic> m) => chat.session.sendGame(m);
}

/// الألعاب في الجروب: العام بمفتاح الجروب، والسري لكل لاعب بمفتاح مشترك معاه.
class _GroupGames implements GameTransport {
  _GroupGames(this.hub, this.group);
  final ChatHub hub;
  final GroupChat group;

  @override
  String get myId => hub.myId;

  @override
  String get myName => hub._me.name;

  @override
  bool get online => group.session.canSend;

  @override
  Future<void> sendAll(Map<String, dynamic> m) => group.session.sendGame(m);

  @override
  Future<void> sendTo(String id, Map<String, dynamic> m) => hub._sendGamePrivate(group, id, m);
}

import 'dart:collection';

import '../core/crypto/kdf.dart';
import '../features/chat/core/chat_session.dart';
import '../features/chat/core/frame_transport.dart';

/// بيربط [ChatSession] بشخص معين عبر الشبكة (Mesh).
///
/// كل اتصال له "رقم جلسة" عشوائي بيتحط قبل كل إطار:  `رقم|الإطار`
///  • اللي بيبدأ الاتصال بيختار الرقم، والتاني بيمشي عليه.
///  • لو وصل hello برقم جديد: الطرف التاني بدأ اتصال جديد (فتح المحادثة أو
///    رجع بعد ما فصل) — بنقفل القديم ونمشي على الجديد.
///  • لو الاتنين بدأوا في نفس اللحظة: رقم صاحب المعرّف الأصغر هو اللي بيكمّل.
///  • أي إطار برقم قديم بيترمي — حتى لو hello. من غير كده، بعد طابور طويل (ملف كبير على البلوتوث) الـ hello
///    القديمة والردود عليها بتوصل بأرقام كل طرف نسيها، فكل واحد بيفتح جلسة "جديدة" والتاني يرد… دوامة مبتقفش.
class PeerLink {
  PeerLink({
    required this.myId,
    required this.peerId,
    required this.session,
    required this.send,
    required this.maxFrame,
    this.incomingWindow = const Duration(seconds: 10),
  });

  final String myId;
  final String peerId;
  final ChatSession session;

  /// يبعت للشخص ده عبر الشبكة.
  final Future<void> Function(String body) send;
  final int Function() maxFrame;

  /// حماية من سيل hello: بحد أقصى [_maxIncoming] جلسات جديدة من التاني في المدة دي.
  final Duration incomingWindow;

  CallbackTransport? _transport;
  String? _sid;
  bool _dialed = false;

  /// أرقام جلسات خلصت (بتاعتي أو اللي اتبدلت) — أي إطار عليها بيترمي.
  final LinkedHashSet<String> _retired = LinkedHashSet<String>();
  static const _maxRetired = 32;

  /// جلسات جديدة بدأها التاني في آخر [incomingWindow].
  final List<DateTime> _incoming = [];
  static const _maxIncoming = 4;

  /// ربط لسه بيتعمل (المفتاح المؤقت بيتولّد): الجلسة لسه مبقتش "securing" بس إحنا خلاص بدأنا.
  int _attaching = 0;

  bool get busy =>
      _attaching > 0 || session.state == SessionState.ready || session.state == SessionState.securing;

  /// يبدأ اتصال جديد (لو مفيش واحد شغال أو بيتعمل).
  void dial() {
    if (busy) return;
    _dialed = true;
    _attach(Kdf.hex(Kdf.randomBytes(4)));
  }

  void _attach(String sid) {
    final old = _sid;
    if (old != null && old != sid) _retire(old);
    _sid = sid;
    final t = CallbackTransport(sender: (frame) => send('$sid|$frame'), maxFrame: maxFrame() - 16);
    _transport = t;
    _attaching++;
    session.attach(t).catchError((Object _) {}).whenComplete(() => _attaching--);
  }

  void _retire(String sid) {
    _retired.remove(sid);
    _retired.add(sid);
    if (_retired.length > _maxRetired) _retired.remove(_retired.first);
  }

  static bool isHello(String body) {
    final bar = body.indexOf('|');
    return bar > 0 && body.startsWith('{"t":"hello"', bar + 1);
  }

  /// إطار وصل من الشخص ده. يرجّع true لو ده اتصال جديد هو اللي بدأه.
  bool onFrame(String body) {
    final bar = body.indexOf('|');
    if (bar <= 0 || bar > 16) return false;
    final sid = body.substring(0, bar);
    final frame = body.substring(bar + 1);
    final t = _transport;
    if (sid == _sid && t != null && !t.isClosed) {
      t.deliver(frame);
      return false;
    }
    // جلسة خلصت (اتبدلت، أو بتاعتي وقفلت): مبنرجعلهاش
    if (_retired.contains(sid) || sid == _sid) return false;
    if (!frame.startsWith('{"t":"hello"')) return false;
    // المحاولة بتاعتي لسه شغالة — حتى لو لسه بتولّد المفتاح (من غيرها، لو الاتنين بدأوا في نفس اللحظة، كل واحد
    // بيروح على رقم التاني ويرمي رقمه، والاتنين يعلقوا)
    final mineInProgress = _dialed && (_attaching > 0 || session.state == SessionState.securing);
    if (mineInProgress && myId.compareTo(peerId) < 0) return false;
    final now = DateTime.now();
    _incoming.removeWhere((at) => now.difference(at) > incomingWindow);
    if (_incoming.length >= _maxIncoming) return false;
    _incoming.add(now);
    _dialed = false;
    _attach(sid);
    _transport!.deliver(frame);
    return true;
  }
}

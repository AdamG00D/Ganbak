import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:nearby_connections/nearby_connections.dart';

import '../core/config.dart';
import '../core/platform/system_bridge.dart';
import '../core/diag.dart';
import '../features/chat/core/chat_errors.dart';
import 'dial_turns.dart';
import 'mesh_link.dart';

/// الربط بالبلوتوث عبر Google Nearby Connections (من غير إنترنت أو اقتران).
///
/// الاستراتيجية P2P_CLUSTER: كل جهاز بيعلن وبيدوّر في نفس الوقت وبيتوصل
/// بأكتر من جهاز، فالأجهزة بتكوّن شبكة والرسايل بتعدّي من جهاز لجهاز (Mesh).
class NearbyLink extends MeshLink {
  NearbyLink(super.myId);

  static const _strategy = Strategy.P2P_CLUSTER;

  /// البلوتوث مبيستحملش وصلات كتير في نفس الوقت.
  static const _maxLinks = 5;

  final Nearby _nearby = Nearby();

  /// endpointId ← معرّف الجهاز (الاسم المُعلن).
  final Map<String, String> _found = {};

  /// أقصى عدد عناوين بنفتكرها (جهاز بيعلن أسامي كتير ميكبّرش الجدول).
  static const _maxFound = 64;
  final DialTurns _turns = DialTurns();

  /// طلب الاتصال اللي لسه مستني (واحد بس في المرة: الطلب بيشغل البلوتوث لحد دقيقة والوصلات التانية بتقف معاه).
  String? _dialing;
  DateTime _dialingSince = DateTime.fromMillisecondsSinceEpoch(0);
  static const _dialTimeout = Duration(seconds: 75);
  final Set<String> _pending = {};
  final Set<String> _connected = {};
  final Set<String> _outgoing = {};

  /// إعادة البحث بعد ما وصلة تقع: البحث من جديد بيبلّغ تاني بالأجهزة اللي لسه موجودة فعلاً، فنعرف مين نطلبه
  /// من غير ما نجرب طلب ممكن يعلّق البلوتوث دقيقة لو الجهاز مشي.
  DateTime _lastRefresh = DateTime.fromMillisecondsSinceEpoch(0);
  int _refreshes = 0;
  bool _refreshing = false;
  static const _refreshAfter = Duration(seconds: 5);
  static const _refreshEvery = Duration(seconds: 15);
  static const _maxRefreshes = 8;

  /// البلوتوث نفسه شغال؟ لو اتقفل وفتح والتطبيق شغال، الإعلان والبحث بيموتوا ومبيرجعوش لوحدهم (اتشاف على
  /// الموبايلات: الموبايل فضل مش شايف حد ومحدش شايفه) — فبنبص عليه كل شوية ونشغّلهم من جديد.
  bool? _radioOn;
  bool _checkingRadio = false;

  /// محاولة طولت أكتر من كده وفشلت = غالباً الجهاز مش موجود.
  static const _hungDial = Duration(seconds: 15);

  /// إطارات وصلت قبل ما النظام يبلّغنا إن الوصلة اتفتحت (بتتسلّم أول ما تتفتح).
  final Map<String, List<String>> _early = {};
  Timer? _timer;
  bool _running = false;

  @override
  int get maxFrame => 30000;

  @override
  bool get supportsVideo => false;

  @override
  bool get supportsCalls => false;

  @override
  int get directFileLimit => 50 * 1024 * 1024;

  @override
  int get groupFileLimit => groupFileBytes;

  @override
  int get floodRate => floodBytesPerSecond;

  /// حد ملفات الجروب وسرعة بثها على البلوتوث — بيستخدمهم كمان اللي على واي فاي بس لو فيه بلوتوث في الشبكة.
  static const groupFileBytes = 8 * 1024 * 1024;
  static const floodBytesPerSecond = 24 * 1024;

  @override
  bool isOutgoing(String link) => _outgoing.contains(link);

  @override
  bool isSlow(String link) => true;

  /// البلوتوث ساعات بيقف ثواني (محاولة اتصال بجهاز تاني)، وNearby عنده متابعة خاصة بيه وبيقول لما الوصلة تقع بجد.
  @override
  Duration silenceLimit(String link) => const Duration(seconds: 30);

  @override
  Future<void> start() async {
    if (_running) return;
    _running = true;
    setPhase(LinkPhase.starting);
    try {
      await _nearby.stopAdvertising();
      await _nearby.stopDiscovery();
      await _nearby.stopAllEndpoints();
    } catch (_) {}
    try {
      await _startAdvertising();
      await _startDiscovery();
    } catch (e) {
      final s = e.toString();
      if (!s.contains('8001') && !s.contains('8002')) {
        _running = false;
        try {
          await _nearby.stopAdvertising();
          await _nearby.stopDiscovery();
        } catch (_) {}
        setPhase(LinkPhase.failed, ChatError.fromNearby(e));
        return;
      }
    }
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _sweep());
    setPhase(LinkPhase.running);
  }

  Future<bool> _startAdvertising() => _nearby.startAdvertising(
        myId,
        _strategy,
        onConnectionInitiated: _onInitiated,
        onConnectionResult: _onResult,
        onDisconnected: _onDisconnected,
        serviceId: AppConfig.nearbyServiceId,
      );

  /// البلوتوث اتقفل/اتفتح؟ لما يرجع: نشغّل الإعلان والبحث من الأول، وننسى العناوين القديمة.
  Future<void> _checkRadio() async {
    if (_checkingRadio) return;
    _checkingRadio = true;
    try {
      final on = await SystemBridge.bluetoothEnabled();
      final was = _radioOn;
      _radioOn = on;
      if (was == true && !on) Diag.log('bt', 'radio-off');
      if (was == false && on && _running) await _restartRadio();
    } catch (_) {
      // من غير القناة (اختبارات) منعرفش: نفضل زي ما إحنا
    } finally {
      _checkingRadio = false;
    }
  }

  Future<void> _restartRadio() async {
    Diag.log('bt', 'radio-on restart');
    for (final id in [for (final e in _found.keys) if (!_connected.contains(e) && !_pending.contains(e)) e]) {
      _found.remove(id);
      _turns.forget(id);
    }
    _dialing = null;
    _refreshes = 0;
    _refreshing = true;
    try {
      await _nearby.stopAdvertising();
      await _nearby.stopDiscovery();
    } catch (_) {}
    try {
      await _startAdvertising();
      await _startDiscovery();
    } catch (e) {
      Diag.log('bt', 'restart-failed ${_code(e)}');
      _radioOn = false; // نجرب تاني في اللفة الجاية
    } finally {
      _refreshing = false;
    }
  }

  Future<bool> _startDiscovery() => _nearby.startDiscovery(
        myId,
        _strategy,
        onEndpointFound: _onFound,
        onEndpointLost: _onLost,
        serviceId: AppConfig.nearbyServiceId,
      );

  /// بعد وقعة: نعيد البحث (أول مرة بعد [_refreshAfter]، وبعدها كل [_refreshEvery]، بحد أقصى [_maxRefreshes]).
  Future<void> _maybeRefresh(DateTime now) async {
    if (_refreshing || _radioOn == false || _dialing != null || _refreshes >= _maxRefreshes) return;
    if (!_turns.anySuspect(now, atLeast: _refreshAfter)) return;
    if (now.difference(_lastRefresh) < _refreshEvery) return;
    _refreshing = true;
    _refreshes++;
    _lastRefresh = now;
    Diag.log('bt', 'refresh n=$_refreshes');
    try {
      await _nearby.stopDiscovery();
      if (_running) await _startDiscovery();
    } catch (e) {
      Diag.log('bt', 'refresh-failed ${_code(e)}');
    } finally {
      _refreshing = false;
    }
  }

  void _suspect(String endpointId) {
    if (!_found.containsKey(endpointId)) return;
    _turns.dropped(endpointId, DateTime.now());
    _refreshes = 0;
  }

  @override
  Future<void> retry() async {
    await stop();
    await start();
  }

  /// الاسم المُعلن على البلوتوث هو معرّف الجهاز (مش اسم صاحبه).
  void _onFound(String endpointId, String nodeId, String serviceId) {
    if (serviceId.isNotEmpty && serviceId != AppConfig.nearbyServiceId) return;
    if (nodeId == myId || !RegExp(r'^[0-9a-f]{16}$').hasMatch(nodeId)) return;
    if (!_found.containsKey(endpointId) && _found.length >= _maxFound) return;
    final now = DateTime.now();
    if (!_found.containsKey(endpointId)) {
      Diag.log('bt', 'found ep=$endpointId node=${Diag.short(nodeId)}');
    } else if (_turns.suspect(endpointId, now)) {
      Diag.log('bt', 'refound ep=$endpointId');
    }
    _found[endpointId] = nodeId;
    _turns.seen(endpointId, now);
    _forgetStale(nodeId, endpointId);
    _maybeRequest(endpointId);
  }

  /// عناوين قديمة لنفس الجهاز (قبل ما يعيد تشغيل التطبيق أو البلوتوث): منحاولش نتصل بيها.
  void _forgetStale(String nodeId, String current) {
    for (final e in [for (final f in _found.entries) if (f.value == nodeId && f.key != current) f.key]) {
      if (_connected.contains(e) || _pending.contains(e)) continue;
      Diag.log('bt', 'stale ep=$e');
      _found.remove(e);
      _turns.forget(e);
    }
  }

  void _dialDone(String endpointId) {
    if (_dialing == endpointId) _dialing = null;
  }

  void _onLost(String? endpointId) {
    if (endpointId == null) return;
    Diag.log('bt', 'lost ep=$endpointId');
    _found.remove(endpointId);
    _turns.forget(endpointId);
  }

  void _sweep() {
    for (final id in _found.keys.toList()) {
      _maybeRequest(id);
    }
    unawaited(_checkRadio());
    unawaited(_maybeRefresh(DateTime.now()));
  }

  void _maybeRequest(String endpointId) {
    final node = _found[endpointId];
    if (!_running || node == null || _radioOn == false) return;
    if (_connected.contains(endpointId) || _pending.contains(endpointId) || isLinked(node)) return;
    if (_connected.length + _pending.length >= _maxLinks) return;
    final now = DateTime.now();
    if (_refreshing || (_dialing != null && now.difference(_dialingSince) < _dialTimeout)) return;
    // صاحب المعرّف الأصغر بيبدأ؛ التاني بيجرب بعد شوية لو مفيش حاجة حصلت
    if (!_turns.tryNow(endpointId, iAmSmaller: myId.compareTo(node) < 0, now: now)) return;
    _dialing = endpointId;
    _dialingSince = now;
    _pending.add(endpointId);
    _outgoing.add(endpointId);
    Diag.log('bt', 'dial ep=$endpointId smaller=${myId.compareTo(node) < 0}');
    _nearby
        .requestConnection(
          myId,
          endpointId,
          onConnectionInitiated: _onInitiated,
          onConnectionResult: _onResult,
          onDisconnected: _onDisconnected,
        )
        .catchError((Object e) {
      Diag.log('bt', 'dial-failed ep=$endpointId ${_code(e)}');
      _dialDone(endpointId);
      _turns.failed(endpointId, DateTime.now());
      if (DateTime.now().difference(now) > _hungDial) _suspect(endpointId);
      _pending.remove(endpointId);
      _outgoing.remove(endpointId);
      return false;
    });
  }

  void _onInitiated(String endpointId, ConnectionInfo info) {
    if (!_running) return;
    Diag.log('bt', 'initiated ep=$endpointId incoming=${info.isIncomingConnection}');
    if (info.isIncomingConnection) {
      if (_connected.length >= _maxLinks + 1) {
        _nearby.rejectConnection(endpointId).catchError((Object _) => false);
        return;
      }
      _pending.add(endpointId);
      // التاني بيطلبنا: لو فشل، نستنى دوره تاني بدل ما نطلب في نفس اللحظة
      _turns.reset(endpointId, DateTime.now());
    }
    // القبول تلقائي: الأمان في التشفير من طرف لطرف فوق الشبكة، مش في الوصلة نفسها
    _nearby.acceptConnection(
      endpointId,
      onPayLoadRecieved: (id, payload) {
        final bytes = payload.bytes;
        if (payload.type != PayloadType.BYTES || bytes == null || bytes.length > 64 * 1024) return;
        final frame = utf8.decode(bytes, allowMalformed: true);
        if (!_connected.contains(id)) {
          final q = _early.putIfAbsent(id, () => []);
          if (q.length < 32) q.add(frame);
          return;
        }
        onFrame?.call(id, frame);
      },
    ).catchError((Object _) {
      _pending.remove(endpointId);
      return false;
    });
  }

  void _onResult(String endpointId, Status result) {
    Diag.log('bt', 'result ep=$endpointId ${result.name} links=${_connected.length}');
    final hung = _dialing == endpointId && DateTime.now().difference(_dialingSince) > _hungDial;
    _dialDone(endpointId);
    _pending.remove(endpointId);
    if (result == Status.CONNECTED && _running) {
      _turns.connected(endpointId);
      final node = _found[endpointId];
      if (node != null) _forgetStale(node, endpointId);
      _connected.add(endpointId);
      onUp?.call(endpointId);
      for (final frame in _early.remove(endpointId) ?? const <String>[]) {
        onFrame?.call(endpointId, frame);
      }
    } else {
      if (_outgoing.contains(endpointId)) _turns.failed(endpointId, DateTime.now());
      if (hung) _suspect(endpointId);
      _outgoing.remove(endpointId);
      _early.remove(endpointId);
    }
  }

  void _onDisconnected(String endpointId) {
    final wasUp = _connected.contains(endpointId);
    if (wasUp) Diag.log('bt', 'disconnected ep=$endpointId');
    _dialDone(endpointId);
    _pending.remove(endpointId);
    _outgoing.remove(endpointId);
    _early.remove(endpointId);
    // الوصلة وقعت: الأصغر يرجع يطلب على طول، والأكبر يستنى دوره من الأول
    _turns.reset(endpointId, DateTime.now());
    // ويمكن يكون مشي: منطلبوش لحد ما البحث يلاقيه تاني
    if (wasUp) _suspect(endpointId);
    if (_connected.remove(endpointId)) onDown?.call(endpointId);
  }

  @override
  Future<void> send(String link, String frame) async {
    if (!_connected.contains(link)) throw StateError('closed');
    await _nearby.sendBytesPayload(link, Uint8List.fromList(utf8.encode(frame)));
  }

  @override
  void drop(String link) {
    _nearby.disconnectFromEndpoint(link).catchError((Object _) {});
    _onDisconnected(link);
  }

  @override
  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    _timer?.cancel();
    try {
      await _nearby.stopAdvertising();
    } catch (_) {}
    try {
      await _nearby.stopDiscovery();
    } catch (_) {}
    try {
      await _nearby.stopAllEndpoints();
    } catch (_) {}
    for (final id in _connected.toList()) {
      _connected.remove(id);
      onDown?.call(id);
    }
    _found.clear();
    _turns.clear();
    _dialing = null;
    _refreshes = 0;
    _radioOn = null;
    _pending.clear();
    _outgoing.clear();
    _early.clear();
    setPhase(LinkPhase.idle);
  }

  /// رقم الخطأ من Nearby (من غير باقي الرسالة).
  static String _code(Object e) => RegExp(r'\d{4,5}').firstMatch(e.toString())?.group(0) ?? e.runtimeType.toString();

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}

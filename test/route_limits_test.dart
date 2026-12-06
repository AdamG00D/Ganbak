import 'package:flutter_test/flutter_test.dart';
import 'package:ganbak/features/chat/core/chat_session.dart';

/// شخص بعيد بقفزات (الطريق فيه بلوتوث عند موبايل في النص): مفيش فيديو، والملفات بحد البلوتوث — حتى لو أنا على
/// واي فاي. اتشاف على الموبايلات: المكالمة كانت بترن عند المتصل ومبتوصلش عند التاني خالص.
void main() {
  test('على نفس الواي فاي مباشرة: فيديو وملفات كبيرة', () {
    var direct = true;
    final s = ChatSession(myName: 'a', maxFileBytes: 1024 * 1024 * 1024)..directWifi = (() => direct);
    expect(s.canSendVideo, isTrue);
    expect(s.limitFor(MediaKind.file), 1024 * 1024 * 1024);
    direct = false;
    expect(s.canSendVideo, isFalse);
    expect(s.limitFor(MediaKind.video), ChatSession.slowFileBytes);
    expect(s.limitFor(MediaKind.image), ChatSession.maxImageBytes);
  });

  test('من غير القيد (الجروبات / الاختبارات): زي الأول', () {
    final s = ChatSession(myName: 'a', allowVideo: false, maxFileBytes: 10);
    expect(s.canSendVideo, isFalse);
    expect(s.fileLimit, 10);
    expect(ChatSession(myName: 'b').canSendVideo, isTrue);
  });
}

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/models.dart';

/// Takım davet bağlantıları: `https://omersarikan35.github.io/katil/?kod=ABCD2345`.
///
/// Bağlantıya dokununca (uygulama yüklüyse) telefon uygulamayı açar; burada
/// kodu yakalayıp [pendingCode]'a koyuyoruz. Ana ekran ([MainShell]) giriş
/// yapılmış olarak açıkken bunu dinler ve "Kadrodaki hangi isim sensin?"
/// ekranını açar. Uygulama yüklü değilse aynı adres web sayfasını açar
/// (kod ve mağaza düğmeleri).
class InviteLinkService {
  InviteLinkService._();

  static const String host = 'omersarikan35.github.io';
  static const String path = '/katil';

  /// Henüz işlenmemiş davet kodu. Giriş yapılmamışsa giriş sonrasına kalır.
  static final ValueNotifier<String?> pendingCode = ValueNotifier<String?>(null);

  static StreamSubscription<Uri>? _sub;

  // Kayıt ya da giriş sırasında uygulama kapanırsa (ör. e-posta doğrulaması
  // için posta uygulamasına geçince) kod kaybolmasın diye telefonda da
  // tutulur; 24 saat sonra geçersiz sayılır.
  static const String _prefCode = 'pending_invite_code';
  static const String _prefAt = 'pending_invite_code_at';
  static const Duration _keepFor = Duration(hours: 24);

  /// Paylaşılacak bağlantı.
  static String linkFor(String code) =>
      Uri.https(host, '$path/', <String, String>{'kod': normalizeInviteCode(code)}).toString();

  /// Bağlantıdan davet kodunu çıkarır; davet bağlantısı değilse null.
  static String? codeFrom(Uri uri) {
    if (uri.host != host || !uri.path.startsWith(path)) return null;
    final String code = normalizeInviteCode(uri.queryParameters['kod'] ?? '');
    return code.length == 8 ? code : null;
  }

  /// Açılış bağlantısını ve uygulama açıkken gelenleri dinlemeye başlar.
  static Future<void> initialize() async {
    if (kIsWeb || _sub != null) return;
    await _restore();
    try {
      final AppLinks links = AppLinks();
      // uriLinkStream açılış bağlantısını da (ilk olay olarak) verir.
      _sub = links.uriLinkStream.listen(_handle, onError: (Object _) {});
    } catch (_) {
      // Bağlantı alınamazsa uygulama normal açılır; kod elle de girilebilir.
    }
  }

  static void _handle(Uri uri) {
    final String? code = codeFrom(uri);
    if (code == null) return;
    pendingCode.value = code;
    unawaited(_save(code));
  }

  /// Bekleyen kodu alır ve siler (katılma ekranı açılırken çağrılır).
  static String? take() {
    final String? code = pendingCode.value;
    if (code == null) return null;
    pendingCode.value = null;
    unawaited(_save(null));
    return code;
  }

  static Future<void> _restore() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? code = prefs.getString(_prefCode);
      final int? at = prefs.getInt(_prefAt);
      if (code == null || at == null) return;
      final DateTime savedAt = DateTime.fromMillisecondsSinceEpoch(at);
      if (DateTime.now().difference(savedAt) > _keepFor) {
        await _save(null);
        return;
      }
      pendingCode.value ??= code;
    } catch (_) {
      // Okunamazsa bağlantıya yeniden dokunmak yeter.
    }
  }

  static Future<void> _save(String? code) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (code == null) {
        await prefs.remove(_prefCode);
        await prefs.remove(_prefAt);
      } else {
        await prefs.setString(_prefCode, code);
        await prefs.setInt(_prefAt, DateTime.now().millisecondsSinceEpoch);
      }
    } catch (_) {}
  }
}

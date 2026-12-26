import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';

/// Bildirim kanalı kimliği.
///
/// AndroidManifest'teki `default_notification_channel_id` ile **aynı** olmak
/// zorunda; uygulama kapalıyken FCM bu kanalı kullanıyor.
const String kMatchChannelId = 'japonkale_matches';

/// Firebase'i platforma uygun yapılandırmayla başlatır.
///
/// Android `google-services.json`'u Gradle eklentisiyle okuyor. iOS'ta
/// GoogleService-Info.plist yerine [AppConfig] değerleri kullanılıyor;
/// eksikse hata fırlatılır ve [PushService.initialize] bunu yakalayıp
/// uygulamayı bildirimsiz çalıştırmaya devam eder.
Future<void> initializeFirebase() async {
  if (Firebase.apps.isNotEmpty) return;
  if (!AppConfig.isIos) {
    await Firebase.initializeApp();
    return;
  }
  if (!AppConfig.isFirebaseIosConfigured) {
    throw StateError(
      'Firebase iOS yapılandırılmamış: FIREBASE_IOS_API_KEY / FIREBASE_IOS_APP_ID.',
    );
  }
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: AppConfig.firebaseIosApiKey,
      appId: AppConfig.firebaseIosAppId,
      messagingSenderId: AppConfig.firebaseMessagingSenderId,
      projectId: AppConfig.firebaseProjectId,
      storageBucket: AppConfig.firebaseStorageBucket,
      iosBundleId: AppConfig.bundleId,
    ),
  );
}

/// Uygulama arka plandayken/kapalıyken gelen mesajlar bu fonksiyonda işlenir.
///
/// Ayrı bir izolatta çalışır: burada UI'ya dokunulamaz ve provider'lara
/// erişilemez. Bildirimi zaten Android sistemi çizdiği için yapılacak bir şey
/// yok; yine de Firebase'i başlatmak gerekiyor, aksi halde çalışma zamanı
/// hatası veriyor. Top-level olmak ZORUNDA (sınıf içine alınamaz).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await initializeFirebase();
}

/// Dokunulan bildirimin yönlendirme bilgisi (FCM `data` alanından).
class NotificationTap {
  const NotificationTap({this.matchId, this.type});

  factory NotificationTap.fromData(Map<String, dynamic> data) => NotificationTap(
        matchId: data['match_id'] as String?,
        type: data['type'] as String?,
      );

  /// Yerel bildirim yükü: "tip|maç_id".
  factory NotificationTap.fromPayload(String? payload) {
    final List<String> parts = (payload ?? '').split('|');
    return NotificationTap(
      type: parts.isNotEmpty && parts[0].isNotEmpty ? parts[0] : null,
      matchId: parts.length > 1 && parts[1].isNotEmpty ? parts[1] : null,
    );
  }

  final String? matchId;
  final String? type;
}

/// Push bildirimlerinin tek giriş noktası.
///
/// Sorumlulukları:
///  * Firebase'i başlatmak,
///  * ana ekranda bildirim iznini istemek ([askPermission]),
///  * FCM cihaz token'ını Supabase'e yazmak (`register_device_token`),
///  * uygulama ön plandayken bildirimi elle çizmek — FCM bu durumda
///    sistem bildirimi göstermez.
class PushService {
  PushService._();

  static final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  static bool _initialized = false;
  static String? _lastRegisteredToken;

  /// Bildirime dokunulduğunda çağrılır (uygulama içi yönlendirme). Ana
  /// ekran açılmadan gelen dokunuş [_pendingTap]'te bekletilir.
  static void Function(NotificationTap tap)? onNotificationTap;
  static NotificationTap? _pendingTap;

  static void _dispatch(NotificationTap tap) {
    final void Function(NotificationTap)? handler = onNotificationTap;
    if (handler == null) {
      _pendingTap = tap;
    } else {
      handler(tap);
    }
  }

  /// Ana ekran hazır olunca bekleyen dokunuşu (ör. uygulama kapalıyken
  /// bildirimden açıldıysa) işler.
  static void consumePendingTap() {
    final NotificationTap? tap = _pendingTap;
    final void Function(NotificationTap)? handler = onNotificationTap;
    if (tap == null || handler == null) return;
    _pendingTap = null;
    handler(tap);
  }

  /// `main()` içinde, Supabase başlatıldıktan sonra bir kez çağrılır.
  ///
  /// Hiçbir adımı uygulamayı çökertmemeli: Firebase yapılandırması eksik bir
  /// derlemede bile uygulama normal çalışmaya devam etsin diye tüm gövde
  /// try/catch içinde.
  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      await initializeFirebase();

      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

      await _setupLocalNotifications();

      // İzin burada İSTENMEZ: açılışta sorulduğunda, tam o anda uygulamadan
      // çıkan kullanıcının kilit ekranında pencere takılı kalabiliyordu.
      // Ana ekran açılınca [askPermission] soruyor. Token izinsiz de alınır.
      if (!_ready.isCompleted) _ready.complete();

      // Oturum açıldığında/kapandığında token'ı kaydet ya da sil.
      Supabase.instance.client.auth.onAuthStateChange.listen((AuthState state) {
        if (state.session != null) {
          syncToken();
        } else {
          _lastRegisteredToken = null;
        }
      });
      await syncToken();

      // Token bazen kendiliğinden yenilenir (uygulama verisi silinince vb.).
      FirebaseMessaging.instance.onTokenRefresh.listen(_saveToken);

      FirebaseMessaging.onMessage.listen(_showForeground);
      // Uygulama arka plandayken dokunulan bildirim.
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        _dispatch(NotificationTap.fromData(message.data));
      });
      // Uygulama tamamen kapalıyken dokunulan bildirim (ayrı bir API).
      final RemoteMessage? initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _dispatch(NotificationTap.fromData(initial.data));

      // Uygulama arka plandan dönünce kaydı yeniden dene (iOS'ta APNs token'ı
      // ilk açılışta geç gelebiliyor; kullanıcı izni sonradan da verebilir).
      _lifecycle ??= AppLifecycleListener(onResume: syncToken);
    } catch (error, stack) {
      debugPrint('PushService başlatılamadı: $error\n$stack');
      // Oturum henüz yoksa, açıldığında hatayı bildir.
      if (Supabase.instance.client.auth.currentSession != null) {
        _report('init_failed', '$error');
      } else {
        Supabase.instance.client.auth.onAuthStateChange.listen((AuthState state) {
          if (state.session != null) _report('init_failed', '$error');
        });
      }
    }
  }

  /// Firebase kullanıma hazır olunca tamamlanır.
  static final Completer<void> _ready = Completer<void>();
  static bool _permissionAsked = false;
  static bool _askingPermission = false;

  /// Bildirim iznini ister (Android 13+ ve iOS). Ana ekran açılınca ve
  /// uygulama öne her geldiğinde çağrılır; açılış başına en çok bir kez sorar.
  ///
  /// Yalnızca uygulama gerçekten ekrandayken sorar: kısa bir süre bekleyip
  /// yeniden bakar, bu arada çıkan kullanıcıya bir sonraki dönüşünde sorulur.
  /// Reddedilirse token yine kayıtlı kalır; kullanıcı ayarlardan izin
  /// verirse ekstra kod gerekmeden bildirimler gelmeye başlar.
  static Future<void> askPermission() async {
    // Başlatılmadıysa (web, widget testi) yapılacak bir şey yok.
    if (!_initialized || _permissionAsked || _askingPermission) return;
    _askingPermission = true;
    try {
      await _ready.future;
      if (!_isOnScreen) return;
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!_isOnScreen) return;
      _permissionAsked = true;
      await FirebaseMessaging.instance.requestPermission();
    } catch (error) {
      debugPrint('Bildirim izni istenemedi: $error');
    } finally {
      _askingPermission = false;
    }
  }

  static bool get _isOnScreen =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  static AppLifecycleListener? _lifecycle;
  static const MethodChannel _iosPushChannel = MethodChannel('japonkale/push');
  static final Set<String> _reported = <String>{};

  /// Push kaydının neden başarısız olduğunu Supabase'e yazar (teşhis için).
  /// Aynı oturumda aynı aşama yalnızca bir kez yazılır. Asla hata fırlatmaz.
  static Future<void> _report(String stage, [String? detail]) async {
    if (!_reported.add(stage)) return;
    if (Supabase.instance.client.auth.currentSession == null) return;
    try {
      await Supabase.instance.client.rpc<dynamic>(
        'log_push_diagnostic',
        params: <String, dynamic>{
          'p_platform': Platform.isIOS ? 'ios' : 'android',
          'p_stage': stage,
          'p_detail': detail == null
              ? null
              : (detail.length > 500 ? detail.substring(0, 500) : detail),
        },
      );
    } catch (_) {
      // Teşhis kaydı da başarısız olursa yapacak bir şey yok.
    }
  }

  /// Mevcut cihaz token'ını Supabase'e yazar. Oturum yoksa hiçbir şey yapmaz.
  static Future<void> syncToken() async {
    if (Supabase.instance.client.auth.currentSession == null) return;
    try {
      // iOS'ta FCM token'ı ancak APNs token'ı geldikten sonra üretilebilir.
      // Bu beklenmezse getToken() null döner ve cihaz hiç kaydolmaz.
      if (Platform.isIOS) {
        String? apns = await FirebaseMessaging.instance.getAPNSToken();
        if (apns == null) {
          // Firebase artık hazır: iOS'tan APNs token'ını yeniden göndermesini
          // iste (açılıştaki ilk teslim Firebase başlamadan önce kayboluyor).
          try {
            await _iosPushChannel.invokeMethod<void>('registerForRemoteNotifications');
          } catch (_) {
            // Eski derlemede kanal yoksa sessizce devam et.
          }
        }
        // APNs kaydı birkaç saniye sürebiliyor; kısa aralıklarla tekrar dene.
        for (int i = 0; apns == null && i < 15; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          apns = await FirebaseMessaging.instance.getAPNSToken();
        }
        if (apns == null) {
          debugPrint('APNs token alınamadı; push kaydı atlandı.');
          final NotificationSettings settings =
              await FirebaseMessaging.instance.getNotificationSettings();
          await _report('apns_null', 'izin: ${settings.authorizationStatus.name}');
          return;
        }
      }

      final String? token = await FirebaseMessaging.instance.getToken();
      if (token != null) {
        await _saveToken(token);
      } else {
        await _report('fcm_token_null');
      }
    } catch (error) {
      debugPrint('FCM token alınamadı: $error');
      await _report('fcm_token_error', '$error');
    }
  }

  /// Çıkış yapmadan **önce** çağrılır; bu cihaza artık bildirim gitmez.
  static Future<void> unregister() async {
    final String? token = _lastRegisteredToken;
    if (token == null) return;
    try {
      await Supabase.instance.client.rpc<dynamic>(
        'unregister_device_token',
        params: <String, dynamic>{'p_token': token},
      );
    } catch (error) {
      debugPrint('Token silinemedi: $error');
    } finally {
      _lastRegisteredToken = null;
    }
  }

  // -------------------------------------------------------------------
  // Yardımcılar
  // -------------------------------------------------------------------

  static Future<void> _saveToken(String token) async {
    // Aynı token'ı her açılışta tekrar yazmayalım.
    if (token == _lastRegisteredToken) return;
    try {
      await Supabase.instance.client.rpc<dynamic>(
        'register_device_token',
        params: <String, dynamic>{
          'p_token': token,
          'p_platform': Platform.isIOS ? 'ios' : 'android',
        },
      );
      _lastRegisteredToken = token;
      await _report('ok');
    } catch (error) {
      debugPrint('Token kaydedilemedi: $error');
      await _report('save_failed', '$error');
    }
  }

  static Future<void> _setupLocalNotifications() async {
    const AndroidInitializationSettings android =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    // Varsayılanı açılışta izin istemek; izin [askPermission] ile soruluyor.
    const DarwinInitializationSettings ios = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    await _local.initialize(
      const InitializationSettings(android: android, iOS: ios),
      onDidReceiveNotificationResponse: (NotificationResponse response) =>
          _dispatch(NotificationTap.fromPayload(response.payload)),
    );

    // Kanal önceden oluşturulmalı; yoksa Android 8+ bildirimi sessizce yutar.
    await _local
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            kMatchChannelId,
            'Maç bildirimleri',
            description: 'Maç teklifleri ve maç durumu değişiklikleri',
            importance: Importance.high,
          ),
        );
  }

  /// Uygulama açıkken push geldiğinde çağrılır (ekranları yenilemek için).
  static VoidCallback? onForegroundMessage;

  static Future<void> _showForeground(RemoteMessage message) async {
    onForegroundMessage?.call();
    final RemoteNotification? notification = message.notification;
    if (notification == null) return;

    await _local.show(
      notification.hashCode,
      notification.title,
      notification.body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          kMatchChannelId,
          'Maç bildirimleri',
          channelDescription: 'Maç teklifleri ve maç durumu değişiklikleri',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      payload: '${message.data['type'] ?? ''}|${message.data['match_id'] ?? ''}',
    );
  }
}

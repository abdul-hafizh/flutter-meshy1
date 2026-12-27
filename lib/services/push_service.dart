import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';

/// Runs in its own isolate while the app is closed. The notification itself
/// is shown by Android from the message; nothing else to do here.
@pragma('vm:entry-point')
Future<void> _onBackgroundMessage(RemoteMessage message) async {
  await Firebase.initializeApp();
}

/// Push notifications (Firebase Cloud Messaging): order and delivery updates
/// show even when the app is closed. This phone's token is sent to the backend
/// after signing in ([register]) and removed on sign-out ([unregister]); the
/// backend pushes every notification it records for the user. Tapping one
/// with an order opens that order ([pendingOrderId]); a chat message opens
/// that chat ([pendingChatId]) — both handled by MainShell.
/// Android only for now.
///
/// Uses FCM registration tokens (getToken / onTokenRefresh / deleteToken),
/// which the backend's firebase-admin sends to. firebase_messaging 17 marks
/// them deprecated in favour of Installation-ID registration, but the token API
/// keeps working as long as that registration isn't switched on in the manifest.
class PushService {
  PushService._();

  static const _channel = AndroidNotificationChannel(
    'petope_default', // same id the backend sends (PushService.js)
    'Notifikasi Petope',
    description: 'Status pesanan, pembayaran, dan pengiriman',
    importance: Importance.high,
  );

  static final _local = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static String? _authToken;
  static String? _fcmToken;
  static StreamSubscription<String>? _refreshSub;

  /// An order to open, from a tapped notification.
  static final pendingOrderId = ValueNotifier<String?>(null);

  /// A chat to open, from a tapped chat notification.
  static final pendingChatId = ValueNotifier<String?>(null);

  /// The chat on screen (set by ChatScreen) — its messages aren't shown as notifications.
  static String? openChatId;

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Once at startup, before runApp. Never throws.
  static Future<void> init() async {
    if (!_supported) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(_onBackgroundMessage);
      await _local.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_notification')),
        onDidReceiveNotificationResponse: (r) => _openPayload(r.payload),
      );
      await _local
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(_channel);
      // App open: Android doesn't show it by itself, so we do.
      FirebaseMessaging.onMessage.listen(_showWhileOpen);
      // Tapped while the app was in the background / closed.
      FirebaseMessaging.onMessageOpenedApp.listen((m) => _openData(m.data));
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _openData(initial.data);
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) _openPayload(launch!.notificationResponse?.payload);
      _ready = true;
    } catch (e) {
      debugPrint('[Push] init gagal: $e');
    }
  }

  /// After signing in (or on start, already signed in): asks for permission
  /// once and sends this phone's token to the backend. Never throws.
  static Future<void> register(String? authToken) async {
    if (!_ready || authToken == null) return;
    _authToken = authToken;
    try {
      final settings = await FirebaseMessaging.instance.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) await _send(token);
      // ignore: deprecated_member_use
      _refreshSub ??= FirebaseMessaging.instance.onTokenRefresh.listen((t) => _send(t));
    } catch (e) {
      debugPrint('[Push] register gagal: $e');
    }
  }

  /// Signing out: the backend forgets this phone and the token is retired. Never throws.
  static Future<void> unregister(String? authToken) async {
    if (!_ready) return;
    final token = _fcmToken;
    _authToken = null;
    _fcmToken = null;
    await _refreshSub?.cancel();
    _refreshSub = null;
    try {
      if (authToken != null && token != null) {
        await http
            .delete(
              Uri.parse('${ApiConfig.baseUrl}/auth/me/push-token'),
              headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $authToken'},
              body: jsonEncode({'Token': token}),
            )
            .timeout(const Duration(seconds: 10));
      }
    } catch (_) {
      // The token is deleted below anyway; the backend drops it on its next push.
    }
    try {
      // ignore: deprecated_member_use
      await FirebaseMessaging.instance.deleteToken();
    } catch (_) {}
  }

  static Future<void> _send(String token) async {
    final auth = _authToken;
    if (auth == null) return;
    try {
      final res = await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/auth/me/push-token'),
            headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $auth'},
            body: jsonEncode({'Token': token, 'Platform': 'android'}),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) _fcmToken = token;
    } catch (_) {
      // Tried again on the next start.
    }
  }

  static Future<void> _showWhileOpen(RemoteMessage message) async {
    final n = message.notification;
    if (n == null) return;
    final chatId = message.data['channelId']?.toString();
    if (chatId != null && chatId == openChatId) return;
    await _local.show(
      id: message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title: n.title,
      body: n.body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@drawable/ic_notification',
          styleInformation: BigTextStyleInformation(n.body ?? ''),
        ),
      ),
      payload: jsonEncode(message.data),
    );
  }

  static void _openPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    try {
      final data = jsonDecode(payload);
      if (data is Map<String, dynamic>) _openData(data);
    } catch (_) {}
  }

  static void _openData(Map<String, dynamic> data) {
    final chatId = data['channelId']?.toString() ?? '';
    if (data['type'] == 'CHAT_MESSAGE' && chatId.isNotEmpty) {
      pendingChatId.value = chatId;
      return;
    }
    final orderId = data['orderId']?.toString() ?? '';
    if (orderId.isNotEmpty) pendingOrderId.value = orderId;
  }
}

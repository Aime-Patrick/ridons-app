import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'api_client.dart';

class PushNotificationService {
  static const _updatesChannelId = 'ridons_ride_updates';
  // New IDs ensure Android applies the alert settings even if an older channel
  // with different sound/vibration settings was already created on-device.
  static const _offerChannelId = 'ridons_ride_offers_v2';
  static const _urgentRideChannelId = 'ridons_ride_alerts_v2';

  PushNotificationService({required ApiClient apiClient}) : _api = apiClient;

  final ApiClient _api;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _foregroundMessageSubscription;
  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  String? _userId;
  bool _firebaseReady = false;
  bool _foregroundNotificationsReady = false;

  Future<void> registerForUser(String userId) async {
    if (userId.isEmpty || _userId == userId) return;
    try {
      await _ensureFirebase();
      final messaging = FirebaseMessaging.instance;
      await _configureForegroundNotifications(messaging);
      final permission = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
        provisional: true,
      );
      if (permission.authorizationStatus == AuthorizationStatus.denied) {
        return;
      }

      _userId = userId;
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await _registerToken(userId, token);
      }
      await _tokenSubscription?.cancel();
      _tokenSubscription = messaging.onTokenRefresh.listen((next) {
        if (next.isNotEmpty) unawaited(_registerToken(userId, next));
      });
    } catch (error) {
      debugPrint('push registration skipped: $error');
    }
  }

  Future<void> unregisterForUser(String userId) async {
    if (userId.isEmpty) return;
    try {
      await _ensureFirebase();
      final messaging = FirebaseMessaging.instance;
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await _api.dio.delete<void>(
          '/devices/register',
          data: {'token': token},
        );
      }
      await messaging.deleteToken();
    } catch (error) {
      debugPrint('push unregistration skipped: $error');
    } finally {
      _userId = null;
      await _tokenSubscription?.cancel();
      _tokenSubscription = null;
      await _foregroundMessageSubscription?.cancel();
      _foregroundMessageSubscription = null;
      _foregroundNotificationsReady = false;
    }
  }

  Future<void> _registerToken(String userId, String token) async {
    await _api.dio.post<void>(
      '/devices/register',
      data: {'token': token, 'platform': _platform, 'appId': 'com.ridons.mobile'},
    );
  }

  Future<void> _configureForegroundNotifications(
    FirebaseMessaging messaging,
  ) async {
    if (_foregroundNotificationsReady) return;

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
    } else if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      const initializationSettings = InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_ridons'),
      );
      await _localNotifications.initialize(settings: initializationSettings);
      final androidNotifications = _localNotifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidNotifications?.createNotificationChannel(
        const AndroidNotificationChannel(
          _updatesChannelId,
          'Ride updates',
          description: 'General updates about your rides.',
          importance: Importance.defaultImportance,
        ),
      );
      await androidNotifications?.createNotificationChannel(
        const AndroidNotificationChannel(
          _offerChannelId,
          'Nearby ride offers',
          description: 'New passenger offers available to you nearby.',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
        ),
      );
      await androidNotifications?.createNotificationChannel(
        const AndroidNotificationChannel(
          _urgentRideChannelId,
          'Important ride alerts',
          description: 'Important updates during an active ride.',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
        ),
      );
    }

    await _foregroundMessageSubscription?.cancel();
    _foregroundMessageSubscription = FirebaseMessaging.onMessage.listen(
      (message) => unawaited(_showForegroundNotification(message)),
    );
    _foregroundNotificationsReady = true;
  }

  Future<void> _showForegroundNotification(RemoteMessage message) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;

    final remoteNotification = message.notification;
    final title = remoteNotification?.title ?? message.data['title']?.toString();
    final body = remoteNotification?.body ?? message.data['body']?.toString();
    if ((title == null || title.isEmpty) && (body == null || body.isEmpty)) {
      return;
    }

    final type = message.data['type']?.toString();
    final isOffer = type == 'incoming_request';
    final isUrgentRideAlert = type == 'driver_arrived';
    final channelId = isOffer
        ? _offerChannelId
        : isUrgentRideAlert
        ? _urgentRideChannelId
        : _updatesChannelId;
    final channelName = isOffer
        ? 'Nearby ride offers'
        : isUrgentRideAlert
        ? 'Important ride alerts'
        : 'Ride updates';
    final shouldAlert = isOffer || isUrgentRideAlert;
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        channelId,
        channelName,
        channelDescription: shouldAlert
            ? 'Sound and vibration for time-sensitive ride notifications.'
            : 'General updates about your rides.',
        importance: shouldAlert ? Importance.max : Importance.defaultImportance,
        priority: shouldAlert ? Priority.max : Priority.defaultPriority,
        icon: 'ic_stat_ridons',
        color: const Color(0xFFC91D22),
        playSound: shouldAlert,
        enableVibration: shouldAlert,
      ),
    );
    try {
      await _localNotifications.show(
        id: message.messageId?.hashCode ?? DateTime.now().millisecondsSinceEpoch,
        title: title,
        body: body,
        notificationDetails: details,
      );
    } catch (error) {
      debugPrint('foreground notification display failed: $error');
    }
  }

  Future<void> _ensureFirebase() async {
    if (_firebaseReady) return;
    try {
      await Firebase.initializeApp();
    } on FirebaseException catch (error) {
      if (error.code != 'duplicate-app') rethrow;
    }
    _firebaseReady = true;
  }

  String get _platform {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
  }

  Future<void> dispose() async {
    await _tokenSubscription?.cancel();
    _tokenSubscription = null;
    await _foregroundMessageSubscription?.cancel();
    _foregroundMessageSubscription = null;
  }
}

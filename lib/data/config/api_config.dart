import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Loaded from `env.json` (emulator). Override with
/// `--dart-define-from-file=env.usb.json` for a USB phone.
abstract final class RidonsEnv {
  static String apiUrl = '';
  static String identityUrl = '';
  static String locationUrl = '';
  static String tripUrl = '';
  static String placesUrl = '';
  static String pricingUrl = '';
  static String notificationUrl = '';
  static String paymentUrl = '';
  static String etaUrl = '';
  static String termsUrl = 'https://www.ridons.com/legal';
  static String privacyUrl = 'https://www.ridons.com/legal/privacy';
  static String policyVersion = '2026-10-17';
  static const _legalConfigCacheKey = 'ridons.legalPolicyConfig';
  static Future<void>? _legalConfigRequest;
  static DateTime? _lastLegalConfigAttempt;
  static const googleIosClientId =
      '88632290482-0sthj8vu62emi08opr5q75bjr2dgbc3q.apps.googleusercontent.com';
  static const googleWebClientId =
      '88632290482-gtgqkg2rfim2g1d4t5o7t2kcok4e2jdi.apps.googleusercontent.com';

  static Future<void> load() async {
    try {
      final raw = await rootBundle.loadString('env.json');
      final map = jsonDecode(raw) as Map<String, dynamic>;
      apiUrl = _str(map, 'RIDONS_API_URL');
      identityUrl = _str(map, 'RIDONS_IDENTITY_URL');
      locationUrl = _str(map, 'RIDONS_LOCATION_URL');
      tripUrl = _str(map, 'RIDONS_TRIP_URL');
      placesUrl = _str(map, 'RIDONS_PLACES_URL');
      pricingUrl = _str(map, 'RIDONS_PRICING_URL');
      notificationUrl = _str(map, 'RIDONS_NOTIFICATION_URL');
      paymentUrl = _str(map, 'RIDONS_PAYMENT_URL');
      etaUrl = _str(map, 'RIDONS_ETA_URL');
      final configuredTerms = _str(map, 'RIDONS_TERMS_URL');
      final configuredPrivacy = _str(map, 'RIDONS_PRIVACY_URL');
      final configuredPolicyVersion = _str(map, 'RIDONS_POLICY_VERSION');
      if (configuredTerms.isNotEmpty) termsUrl = configuredTerms;
      if (configuredPrivacy.isNotEmpty) privacyUrl = configuredPrivacy;
      if (configuredPolicyVersion.isNotEmpty) {
        policyVersion = configuredPolicyVersion;
      }
    } catch (_) {}

    const defineApi = String.fromEnvironment('RIDONS_API_URL');
    const defineIdentity = String.fromEnvironment('RIDONS_IDENTITY_URL');
    const defineLocation = String.fromEnvironment('RIDONS_LOCATION_URL');
    const defineTrip = String.fromEnvironment('RIDONS_TRIP_URL');
    const definePlaces = String.fromEnvironment('RIDONS_PLACES_URL');
    const definePricing = String.fromEnvironment('RIDONS_PRICING_URL');
    const defineNotification = String.fromEnvironment(
      'RIDONS_NOTIFICATION_URL',
    );
    const definePayment = String.fromEnvironment('RIDONS_PAYMENT_URL');
    const defineEta = String.fromEnvironment('RIDONS_ETA_URL');
    const defineTerms = String.fromEnvironment('RIDONS_TERMS_URL');
    const definePrivacy = String.fromEnvironment('RIDONS_PRIVACY_URL');
    const definePolicyVersion = String.fromEnvironment('RIDONS_POLICY_VERSION');
    if (defineApi.isNotEmpty) apiUrl = defineApi;
    if (defineIdentity.isNotEmpty) identityUrl = defineIdentity;
    if (defineLocation.isNotEmpty) locationUrl = defineLocation;
    if (defineTrip.isNotEmpty) tripUrl = defineTrip;
    if (definePlaces.isNotEmpty) placesUrl = definePlaces;
    if (definePricing.isNotEmpty) pricingUrl = definePricing;
    if (defineNotification.isNotEmpty) notificationUrl = defineNotification;
    if (definePayment.isNotEmpty) paymentUrl = definePayment;
    if (defineEta.isNotEmpty) etaUrl = defineEta;
    if (defineTerms.isNotEmpty) termsUrl = defineTerms;
    if (definePrivacy.isNotEmpty) privacyUrl = definePrivacy;
    if (definePolicyVersion.isNotEmpty) policyVersion = definePolicyVersion;

    await _loadCachedLegalConfig();
  }

  static Future<void> refreshLegalPolicyConfig() {
    final inFlight = _legalConfigRequest;
    if (inFlight != null) return inFlight;
    final lastAttempt = _lastLegalConfigAttempt;
    if (lastAttempt != null &&
        DateTime.now().difference(lastAttempt) < const Duration(minutes: 1)) {
      return Future<void>.value();
    }

    final request = _fetchLegalPolicyConfig();
    _legalConfigRequest = request;
    return request.whenComplete(() {
      _lastLegalConfigAttempt = DateTime.now();
      _legalConfigRequest = null;
    });
  }

  static Future<void> _fetchLegalPolicyConfig() async {
    final gateway = defaultGatewayUrl().replaceFirst(RegExp(r'/$'), '');
    if (gateway.isEmpty) return;
    try {
      final response = await Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 2),
          receiveTimeout: const Duration(seconds: 2),
        ),
      ).get<Map<String, dynamic>>('$gateway/public/app-config/legal');
      final data = response.data;
      if (data == null || !_applyLegalConfig(data)) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_legalConfigCacheKey, jsonEncode(data));
    } catch (_) {
      // Use the last cached or bundled legal configuration while offline.
    }
  }

  static Future<void> _loadCachedLegalConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_legalConfigCacheKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) _applyLegalConfig(decoded);
    } catch (_) {
      // A missing or invalid cache must not prevent app startup.
    }
  }

  static bool _applyLegalConfig(Map<String, dynamic> config) {
    final nextTerms = _httpsUrl(config['termsUrl']);
    final nextPrivacy = _httpsUrl(config['privacyUrl']);
    final nextVersion = config['policyVersion'];
    if (nextTerms == null ||
        nextPrivacy == null ||
        nextVersion is! String ||
        nextVersion.trim().isEmpty) {
      return false;
    }
    termsUrl = nextTerms;
    privacyUrl = nextPrivacy;
    policyVersion = nextVersion.trim();
    return true;
  }

  static String? _httpsUrl(Object? value) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return uri.toString();
  }

  static String _str(Map<String, dynamic> map, String key) {
    final value = map[key];
    return value is String ? value : '';
  }
}

/// Gateway the app talks to. Dart-define → env.json → platform default.
String defaultGatewayUrl() {
  const fromDefine = String.fromEnvironment('RIDONS_API_URL', defaultValue: '');
  if (fromDefine.isNotEmpty) return fromDefine;
  if (RidonsEnv.apiUrl.isNotEmpty) return RidonsEnv.apiUrl;
  if (kIsWeb) return 'http://127.0.0.1:8100';
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      return 'http://10.0.2.2:8100';
    default:
      return 'http://127.0.0.1:8100';
  }
}

String e164Phone(String localDigits, {String countryCode = '+250'}) {
  var digits = localDigits.replaceAll(RegExp(r'\D'), '');
  final callingCode = countryCode.replaceAll('+', '');
  if (digits.startsWith(callingCode)) {
    digits = digits.substring(callingCode.length);
  }
  if (digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  return '$countryCode$digits';
}

bool isValidRwandaLocal(String localDigits) {
  return isValidPhoneForCountry(
    localDigits,
    iso2: 'RW',
    dialCode: '+250',
    minLength: 9,
    maxLength: 9,
  );
}

bool isValidPhoneForCountry(
  String localDigits, {
  required String iso2,
  required String dialCode,
  int minLength = 4,
  int maxLength = 14,
}) {
  var digits = localDigits.replaceAll(RegExp(r'\D'), '');
  final callingCode = dialCode.replaceAll('+', '');
  if (digits.startsWith(callingCode)) {
    digits = digits.substring(callingCode.length);
  }
  if (digits.startsWith('0')) {
    digits = digits.substring(1);
  }
  if (iso2.toUpperCase() == 'RW') {
    return RegExp(r'^7\d{8}$').hasMatch(digits);
  }
  return digits.length >= minLength && digits.length <= maxLength;
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/app_role.dart';
import '../../domain/models/fare_pricing_config.dart';
import '../../domain/models/phone_country.dart';

class PrefsStore {
  static const _onboarded = 'ridons.onboarded';
  static const _role = 'ridons.role';
  static const _notifRides = 'ridons.notif.rides';
  static const _notifOffers = 'ridons.notif.offers';
  static const _notifSafety = 'ridons.notif.safety';
  static const _emergency = 'ridons.emergency.contacts';
  static const _themeMode = 'ridons.themeMode';
  static const _locationPromptDismissed = 'ridons.location.promptDismissed';
  static const _offlineFarePricing = 'ridons.pricing.offlineConfig';
  static const _phoneCountries = 'ridons.auth.phoneCountries';

  Future<PhoneCountriesConfig?> readPhoneCountries() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_phoneCountries);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      return PhoneCountriesConfig.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  Future<void> savePhoneCountries(PhoneCountriesConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_phoneCountries, jsonEncode(config.toJson()));
  }

  Future<FarePricingConfig?> readOfflineFarePricing() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_offlineFarePricing);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic>) return null;
      final config = FarePricingConfig.fromJson(json);
      if (config.baseFareRwf <= 0 ||
          config.perKmRwf <= 0 ||
          config.minFareRwf <= 0 ||
          config.fareMultiplier <= 0) {
        return null;
      }
      return config;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveOfflineFarePricing(FarePricingConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_offlineFarePricing, jsonEncode(config.toJson()));
  }

  Future<bool> locationPromptDismissed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_locationPromptDismissed) ?? false;
  }

  Future<void> setLocationPromptDismissed(bool dismissed) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_locationPromptDismissed, dismissed);
  }

  Future<bool> isOnboarded() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_onboarded) ?? false;
  }

  Future<void> setOnboarded() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboarded, true);
  }

  Future<AppRole?> readRole() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_role);
    return switch (raw) {
      'driver' => AppRole.driver,
      'passenger' => AppRole.passenger,
      _ => null,
    };
  }

  Future<void> setRole(AppRole role) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_role, role.name);
  }

  Future<bool> rideNotifications() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_notifRides) ?? true;
  }

  Future<bool> offerNotifications() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_notifOffers) ?? true;
  }

  Future<bool> safetyNotifications() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_notifSafety) ?? true;
  }

  Future<void> setRideNotifications(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_notifRides, value);
  }

  Future<void> setOfferNotifications(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_notifOffers, value);
  }

  Future<void> setSafetyNotifications(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_notifSafety, value);
  }

  Future<List<String>> emergencyContacts() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_emergency) ?? const [];
  }

  Future<void> setEmergencyContacts(List<String> contacts) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_emergency, contacts);
  }

  Future<void> clearPrivateAccountData() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_emergency);
    await prefs.remove(_role);
  }

  Future<ThemeMode> readThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return switch (prefs.getString(_themeMode)) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeMode, switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    });
  }
}

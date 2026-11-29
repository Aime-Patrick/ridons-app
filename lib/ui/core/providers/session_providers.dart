import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/config/api_config.dart';
import '../../../data/repositories/auth_repository.dart';
import '../../../data/repositories/phone_countries_repository.dart';
import '../../../data/repositories/pricing_repository.dart';
import '../../../data/services/api_client.dart';
import '../../../data/services/google_sign_in_service.dart';
import '../../../data/services/apple_sign_in_service.dart';
import '../../../data/services/coverage_api.dart';
import '../../../data/services/campaign_api.dart';
import '../../../data/services/geo_api.dart';
import '../../../data/services/driver_documents_service.dart';
import '../../../data/services/notification_api.dart';
import '../../../data/services/push_notification_service.dart';
import '../../../data/services/pricing_api.dart';
import '../../../data/services/prefs_store.dart';
import '../../../data/services/pending_driver_document_store.dart';
import '../../../data/services/recent_places_store.dart';
import '../../../data/services/realtime_client.dart';
import '../../../data/services/token_store.dart';
import '../../../data/services/trip_api.dart';
import '../../../data/services/support_api.dart';
import '../../../domain/models/app_role.dart';
import '../../../domain/models/app_campaign.dart';
import '../../../domain/models/phone_country.dart';
import '../../../domain/models/session_user.dart';
import '../../features/auth/view_models/auth_view_model.dart';
import '../../features/account/view_models/driver_documents_view_model.dart';
import '../../features/account/view_models/account_deletion_view_model.dart';
import '../../features/notifications/view_models/notification_center_view_model.dart';
import '../../../data/repositories/driver_documents_repository.dart';
import 'app_role_provider.dart';

final tokenStoreProvider = Provider<TokenStore>((ref) => TokenStore());
final prefsStoreProvider = Provider<PrefsStore>((ref) => PrefsStore());

final apiClientProvider = Provider<ApiClient>((ref) {
  final client = ApiClient(
    baseUrl: defaultGatewayUrl(),
    tokenStore: ref.watch(tokenStoreProvider),
  );
  ref.onDispose(() => unawaited(client.dispose()));
  return client;
});

final geoApiProvider = Provider<GeoApi>((ref) {
  return GeoApi(ref.watch(apiClientProvider));
});

final coverageApiProvider = Provider<CoverageApi>((ref) {
  return CoverageApi(ref.watch(apiClientProvider));
});

final campaignApiProvider = Provider<CampaignApi>((ref) {
  return CampaignApi(ref.watch(apiClientProvider));
});

final activeCampaignsProvider =
    FutureProvider.family<List<AppCampaign>, AppRole>((ref, role) {
      // Refresh the per-role feed when the signed-in account changes.
      final session = ref.watch(authSessionProvider).asData?.value;
      if (session == null) return Future.value(const <AppCampaign>[]);
      final refreshTimer = Timer(
        const Duration(minutes: 3),
        () => ref.invalidateSelf(),
      );
      ref.onDispose(refreshTimer.cancel);
      return ref
          .watch(campaignApiProvider)
          .activeFor(role, accountId: session.user.id);
    });

final tripApiProvider = Provider<TripApi>((ref) {
  return TripApi(ref.watch(apiClientProvider));
});

final pricingApiProvider = Provider<PricingApi>((ref) {
  return PricingApi(ref.watch(apiClientProvider));
});

final pricingRepositoryProvider = Provider<PricingRepository>((ref) {
  return PricingRepository(
    api: ref.watch(pricingApiProvider),
    prefs: ref.watch(prefsStoreProvider),
  );
});

class PhoneCountriesController extends ChangeNotifier {
  PhoneCountriesController(this._repo);

  final PhoneCountriesRepository _repo;
  PhoneCountriesConfig _config = PhoneCountriesConfig.fallback;
  bool _loaded = false;

  PhoneCountriesConfig get config => _config;
  List<PhoneCountry> get countries => _config.countries;
  PhoneCountry get defaultCountry => _config.resolvedDefault;
  bool get loaded => _loaded;

  Future<void> syncOnStartup() async {
    final cached = await _repo.loadCachedOrFallback();
    _config = cached;
    notifyListeners();
    await refresh();
  }

  Future<void> refresh() async {
    _config = await _repo.refresh();
    _loaded = true;
    notifyListeners();
  }
}

final phoneCountriesRepositoryProvider = Provider<PhoneCountriesRepository>((
  ref,
) {
  return PhoneCountriesRepository(
    apiClient: ref.watch(apiClientProvider),
    prefs: ref.watch(prefsStoreProvider),
  );
});

final phoneCountriesProvider = ChangeNotifierProvider<PhoneCountriesController>(
  (ref) {
    return PhoneCountriesController(
      ref.watch(phoneCountriesRepositoryProvider),
    );
  },
);

final supportApiProvider = Provider<SupportApi>((ref) {
  return SupportApi(ref.watch(apiClientProvider));
});

final accountDeletionViewModelProvider =
    ChangeNotifierProvider.autoDispose<AccountDeletionViewModel>((ref) {
      return AccountDeletionViewModel(ref.watch(supportApiProvider));
    });

final notificationApiProvider = Provider<NotificationApi>((ref) {
  return NotificationApi(ref.watch(apiClientProvider));
});

final pushNotificationServiceProvider = Provider<PushNotificationService>((
  ref,
) {
  final service = PushNotificationService(
    apiClient: ref.watch(apiClientProvider),
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

final driverDocumentsRepositoryProvider = Provider<DriverDocumentsRepository>((
  ref,
) {
  return DriverDocumentsRepository(
    DriverDocumentsService(ref.watch(apiClientProvider)),
  );
});

final driverDocumentsViewModelProvider =
    ChangeNotifierProvider<DriverDocumentsViewModel>((ref) {
      return DriverDocumentsViewModel(
        ref.watch(driverDocumentsRepositoryProvider),
      );
    });

final realtimeClientProvider = Provider<RealtimeClient>((ref) {
  final client = RealtimeClient(
    wsUrl: defaultGatewayUrl(),
    readToken: () => ref.read(tokenStoreProvider).readAccess(),
  );
  ref.onDispose(client.dispose);
  return client;
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return RemoteAuthRepository(
    apiClient: ref.watch(apiClientProvider),
    tokenStore: ref.watch(tokenStoreProvider),
  );
});

final authSessionProvider =
    AsyncNotifierProvider<AuthSessionNotifier, AuthSession?>(
      AuthSessionNotifier.new,
    );

class AuthSessionNotifier extends AsyncNotifier<AuthSession?> {
  bool _readyForSessionEvents = false;

  @override
  Future<AuthSession?> build() async {
    final expirationSubscription = ref
        .read(apiClientProvider)
        .sessionExpired
        .listen((_) {
          if (_readyForSessionEvents) {
            _readyForSessionEvents = false;
            unawaited(clear());
          }
        });
    ref.onDispose(() => unawaited(expirationSubscription.cancel()));

    final session = await ref.read(authRepositoryProvider).restore();
    _readyForSessionEvents = true;
    if (session != null) {
      ref.read(appRoleProvider.notifier).state = session.user.role;
    } else {
      final stored = await ref.read(prefsStoreProvider).readRole();
      if (stored != null) {
        ref.read(appRoleProvider.notifier).state = stored;
      }
    }
    return session;
  }

  Future<void> setSession(AuthSession session) async {
    _readyForSessionEvents = true;
    state = AsyncData(session);
    ref.read(appRoleProvider.notifier).state = session.user.role;
  }

  Future<AuthSession> switchMode(AppRole mode) async {
    final session = await ref.read(authRepositoryProvider).switchMode(mode);
    _readyForSessionEvents = true;
    state = AsyncData(session);
    ref.read(appRoleProvider.notifier).state = session.user.role;
    return session;
  }

  /// Soft refresh of `/me` without clearing tokens on transient failures.
  Future<void> refreshProfile({bool onlyIfChanged = false}) async {
    final current = state.asData?.value;
    if (current == null) return;
    try {
      final response = await ref
          .read(apiClientProvider)
          .dio
          .get<Map<String, dynamic>>('/me');
      final userMap =
          (response.data?['user'] as Map<String, dynamic>?) ?? const {};
      final session = AuthSession(
        token: current.token,
        user: SessionUser.fromJson(userMap),
      );

      // Approval changes are written to the database after the current JWT
      // was issued. Re-issue the token when the driver's status changes so
      // the gateway and downstream services receive the same fresh decision.
      final verificationChanged =
          current.user.verificationStatus != session.user.verificationStatus;
      if (current.user.role.isDriver && verificationChanged) {
        final refreshed = await ref
            .read(authRepositoryProvider)
            .refreshSession();
        if (refreshed != null) {
          state = AsyncData(refreshed);
          ref.read(appRoleProvider.notifier).state = refreshed.user.role;
          return;
        }
      }
      if (onlyIfChanged) return;
      state = AsyncData(session);
      ref.read(appRoleProvider.notifier).state = session.user.role;
    } catch (_) {
      // Keep current session if refresh fails (network / gateway).
    }
  }

  Future<void> clear() async {
    final current = state.asData?.value;
    if (current != null) {
      await ref
          .read(pushNotificationServiceProvider)
          .unregisterForUser(current.user.id);
    }
    await ref.read(authRepositoryProvider).logout();
    state = const AsyncData(null);
  }

  /// Removes local account-linked data after a deletion request is accepted.
  /// The server remains the authority for deleting or retaining server records.
  Future<void> clearAfterDeletion(String userId) async {
    try {
      await ref.read(pushNotificationServiceProvider).unregisterForUser(userId);
    } catch (_) {}
    try {
      await RecentPlacesStore().clear(userId);
    } catch (_) {}
    try {
      await PendingDriverDocumentStore().clearForOwner(userId);
    } catch (_) {}
    try {
      await ref.read(prefsStoreProvider).clearPrivateAccountData();
    } catch (_) {}
    try {
      await ref.read(authRepositoryProvider).logout();
    } finally {
      state = const AsyncData(null);
    }
  }
}

final onboardedProvider = FutureProvider<bool>((ref) {
  return ref.read(prefsStoreProvider).isOnboarded();
});

final restoredRoleProvider = FutureProvider<AppRole?>((ref) {
  return ref.read(prefsStoreProvider).readRole();
});

final authViewModelProvider = ChangeNotifierProvider<AuthViewModel>((ref) {
  return AuthViewModel(
    authRepository: ref.watch(authRepositoryProvider),
    googleSignIn: GoogleSignInService(),
    appleSignIn: AppleSignInService(),
  );
});

final notificationCenterProvider =
    ChangeNotifierProvider<NotificationCenterViewModel>((ref) {
      final session = ref.watch(authSessionProvider).asData?.value;
      final viewModel = NotificationCenterViewModel(
        api: ref.watch(notificationApiProvider),
        realtime: ref.watch(realtimeClientProvider),
        userId: session?.user.id ?? '',
      );
      return viewModel;
    });

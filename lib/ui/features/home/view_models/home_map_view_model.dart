import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../../data/services/coverage_api.dart';
import '../../../../data/services/geo_api.dart';
import '../../../../data/services/location_service.dart';
import '../../../../data/services/places_service.dart';
import '../../../../data/repositories/pricing_repository.dart';
import '../../../../data/services/prefs_store.dart';
import '../../../../data/services/recent_places_store.dart';
import '../../../../data/services/realtime_client.dart';
import '../../../../data/services/routing_service.dart';
import '../../../../data/services/trip_api.dart';
import '../../../../data/services/support_api.dart';
import '../../../../domain/models/cancellation_reason.dart';
import '../../../../domain/models/coverage_decision.dart';
import '../../../../domain/models/geo_place.dart';
import '../../../../domain/models/fare_estimate.dart';
import '../../../../domain/models/fare_policy.dart';
import '../../../../domain/models/live_driver.dart';
import '../../../../domain/models/ride_bid.dart';
import '../../../../domain/models/ride_stage.dart';

class MatchedDriver {
  const MatchedDriver({
    required this.name,
    required this.plate,
    required this.rating,
    this.avatarUrl,
  });

  final String name;
  final String plate;
  final double rating;
  final String? avatarUrl;
}

class _TrackedDriver {
  _TrackedDriver({
    required this.id,
    required this.target,
    required this.display,
    required this.headingDeg,
    required this.speedKmh,
  });

  final String id;
  LatLng target;
  LatLng display;
  double headingDeg;
  double speedKmh;
}

/// Passenger home map: permissions, places, offer, match, live geo.
class HomeMapViewModel extends ChangeNotifier {
  HomeMapViewModel({
    required this._locationService,
    required this._placesService,
    required this._routingService,
    required this._geoApi,
    required this._realtime,
    required this._coverageApi,
    required this._prefsStore,
    this._tripApi,
    this._pricingRepository,
    this._supportApi,
    RecentPlacesStore? recentPlacesStore,
    this.passengerName = '',
    this.passengerId = '',
  }) : _recentPlacesStore = recentPlacesStore ?? RecentPlacesStore();

  final LocationService _locationService;
  final PlacesService _placesService;
  final RoutingService _routingService;
  final GeoApi _geoApi;
  final RealtimeClient _realtime;
  final CoverageApi _coverageApi;
  final PrefsStore _prefsStore;
  final TripApi? _tripApi;
  final PricingRepository? _pricingRepository;
  final SupportApi? _supportApi;
  final RecentPlacesStore _recentPlacesStore;
  final String passengerName;
  final String passengerId;

  MatchedDriver? matchedDriver;
  String driverPhone = '';
  List<RideBid> counterOffers = const [];
  bool bidBusy = false;
  String? bidError;

  RideStage stage = RideStage.route;
  bool locationPromptNeeded = false;
  bool locationFixUnavailable = false;
  bool locationPermissionMissing = false;
  bool locationHintLoading = false;
  bool bootstrapped = false;
  LocationField activeField = LocationField.dropoff;
  GeoPlace? pickup;
  GeoPlace? dropoff;
  GeoPlace? pickCandidate;
  List<GeoPlace> suggestions = const [];
  List<GeoPlace> recentDestinations = const [];
  bool searchingPlaces = false;
  bool placeSearchFailed = false;
  List<LatLng> routePoints = const [];
  List<RouteResult> routeAlternatives = const [];
  List<RouteStep> routeSteps = const [];
  List<LatLng> driverTrackPoints = const [];
  List<LiveMapMarker> nearbyDrivers = const [];
  int offeredPrice = 0;
  FareEstimate? fareEstimate;
  bool loadingFareEstimate = false;
  String? fareEstimateError;
  int agreedFare = 0;
  int driversNotified = 0;
  Duration offerTimer = Duration.zero;
  Duration offerTtlTotal = Duration.zero;
  String paymentMethod = 'Cash';
  bool loadingRoute = false;
  bool locating = false;
  int rating = 0;
  String searchQuery = '';
  String recordNumber = '';
  String? liveRequestId;
  String? liveRideId;
  String liveRideStatus = '';
  bool lastOfferMissed = false;
  bool lastOfferHadRiders = false;
  double tripKm = 0;
  int tripDurationMin = 0;
  String routeMethod = '';
  GeoPlace? _quotedPickup;
  GeoPlace? _quotedDropoff;
  Future<void>? _routeRefreshFuture;
  int? etaMinutes;
  double? etaDistanceKm;
  String? focusedDriverId;
  String ratingComment = '';
  bool ratingBusy = false;
  String? ratingError;
  bool sharingTrip = false;
  String? shareError;
  bool sosBusy = false;
  String? sosError;
  bool driverArrivedNotice = false;
  CoverageDecision? coverageDecision;
  String? coverageError;
  bool checkingCoverage = false;
  int _coverageRequestGeneration = 0;
  bool _coverageRequestedForBooking = false;

  Timer? _ticker;
  Timer? _matchTimer;
  Timer? _searchDebounce;
  Timer? _interp;
  Timer? _pingTimer;
  Timer? _etaTimer;
  Timer? _movingRouteDebounce;
  DateTime? _lastLocationPingAt;
  var _locationPingBusy = false;
  StreamSubscription<Position>? _gpsSub;
  StreamSubscription<RealtimeMessage>? _wsSub;
  Position? _lastFix;
  LatLng? _lastCoverageLocation;
  DateTime? _lastCoverageCheckAt;
  double _gpsSpeedKmh = 0;
  final Map<String, _TrackedDriver> _tracked = {};
  bool _liveStarted = false;
  bool _pickupFollowsGps = true;
  Timer? _nameDebounce;
  LatLng? _lastRoutedPickup;
  LatLng? _lastPickupLabelPoint;
  int _pickupNameGeneration = 0;

  bool _openedPickerFromSearch = false;
  RideStage? _stageBeforeSearch;
  int _routeGen = 0;

  String get tripDistanceLabel => '${tripKm.toStringAsFixed(1)} Km';

  String get tripEtaLabel {
    if (tripDurationMin < 1) return '—';
    return '$tripDurationMin min';
  }

  String get etaLabel {
    final minutes =
        etaMinutes ??
        (stage == RideStage.matched
            ? null
            : (tripDurationMin > 0 ? tripDurationMin : null));
    if (minutes == null) return '—';
    if (minutes < 1) return '<1 min';
    return '$minutes min';
  }

  String get etaDistanceLabel {
    final distance = etaDistanceKm;
    if (distance == null) return '—';
    if (distance < 0.1) return '<0.1 Km';
    return '${distance.toStringAsFixed(1)} Km';
  }

  String get driverReceiptLabel {
    final driver = matchedDriver;
    if (driver == null || driver.name.trim().isEmpty) {
      return 'driver_details_pending';
    }
    final parts = driver.name.trim().split(RegExp(r'\s+'));
    final short = parts.length <= 1
        ? driver.name
        : '${parts.sublist(0, parts.length - 1).join(' ')} ${parts.last[0]}.';
    return driver.plate.trim().isEmpty ? short : '$short - ${driver.plate}';
  }

  int get payableFare => agreedFare > 0 ? agreedFare : offeredPrice;

  String get receiptSummary {
    return 'Ridons $recordNumber\n'
        'Paid to the driver  $payableFare Rwf\n'
        '$pickupLabel → $dropoffLabel  $tripDistanceLabel\n'
        'Driver  $driverReceiptLabel';
  }

  String get pickupLabel => pickup?.name ?? 'my_location';
  String get dropoffLabel => dropoff?.name ?? '';

  String get rideStatusLabel {
    switch (liveRideStatus) {
      case 'en_route':
        return 'driver_on_the_way';
      case 'arrived':
        return 'driver_has_arrived';
      case 'in_progress':
        return 'heading_to_destination';
      case 'completed':
        return 'trip_complete';
      default:
        return 'match_found';
    }
  }

  /// During in_progress, returns the destination name so the sheet can show
  /// it as the title instead of a generic key.
  String get tripDestinationLabel {
    final dest = dropoff?.name.trim() ?? '';
    return dest.isNotEmpty ? dest : '';
  }

  bool get isInProgress => liveRideStatus == 'in_progress';

  bool get hasRoute =>
      pickup != null && dropoff != null && routePoints.length >= 2;

  bool get hasAcceptedOffer => counterOffers.any((bid) => !bid.isCounter);

  String get timerLabel {
    if (offerTimer == Duration.zero) return '';
    final minutes = offerTimer.inMinutes;
    final seconds = offerTimer.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  LatLng? get userPoint {
    final fix = _lastFix;
    if (fix != null) {
      // Reverse-geocoded place coordinates are labels, not a replacement for
      // the device fix. Keep the marker and all presence requests on GPS.
      return LatLng(fix.latitude, fix.longitude);
    }
    final origin = pickup;
    if (origin == null) return null;
    return LatLng(origin.latitude, origin.longitude);
  }

  bool get hasGpsFix => _lastFix != null;

  bool get interceptsSystemBack => switch (stage) {
    RideStage.search ||
    RideStage.pickOnMap ||
    RideStage.estimate ||
    RideStage.preview ||
    RideStage.success => true,
    RideStage.route ||
    RideStage.offering ||
    RideStage.matched ||
    RideStage.payment => false,
  };

  bool get showingRecentDestinations =>
      activeField == LocationField.dropoff && searchQuery.trim().isEmpty;

  bool get coverageNeedsUserAction =>
      coverageDecision?.allowed == false ||
      (coverageError != null && _coverageRequestedForBooking);

  bool get canConfirmOffer =>
      !loadingFareEstimate &&
      !checkingCoverage &&
      coverageError == null &&
      coverageDecision?.allowed != false &&
      offeredPrice > 0;

  bool get coverageNeedsPickupChange =>
      coverageDecision?.pickupNeedsChange ?? true;

  String get coverageStatusKey =>
      coverageError ?? coverageDecision?.messageKey ?? 'coverage_checking';

  double get gpsAccuracyMeters {
    final accuracy = _lastFix?.accuracy;
    if (accuracy == null || !accuracy.isFinite || accuracy <= 0) return 28;
    return accuracy.clamp(12, 42);
  }

  bool get pickupIsUser => _pickupFollowsGps;

  LatLng get mapCenter {
    final candidate = pickCandidate;
    if (candidate != null) {
      return LatLng(candidate.latitude, candidate.longitude);
    }
    final dest = dropoff;
    if (dest != null) {
      return LatLng(dest.latitude, dest.longitude);
    }
    final you = userPoint;
    if (you != null) return you;
    final origin = pickup;
    if (origin != null) {
      return LatLng(origin.latitude, origin.longitude);
    }
    // Fall back to Kigali city center while GPS is resolving.
    // The map will pan to the user's actual location once a fix arrives.
    return const LatLng(-1.9441, 30.0619);
  }

  Future<void> bootstrap() async {
    stage = RideStage.route;
    _coverageRequestedForBooking = false;
    var granted = false;
    try {
      granted = await _locationService.hasLocationPermission();
    } catch (_) {
      // Treat a permission-service failure like unavailable permission and let
      // the passenger continue to the map instead of leaving startup pending.
    }
    bootstrapped = true;
    if (granted) {
      locationPromptNeeded = false;
      locationFixUnavailable = false;
      locationPermissionMissing = false;
      locating = false;
      checkingCoverage = false;
      notifyListeners();
      unawaited(_afterLocationGranted());
      return;
    }

    var dismissed = false;
    try {
      dismissed = await _prefsStore.locationPromptDismissed();
    } catch (_) {}
    locating = false;
    checkingCoverage = false;
    locationPromptNeeded = !dismissed;
    locationFixUnavailable = dismissed;
    locationPermissionMissing = true;
    notifyListeners();
    if (dismissed) unawaited(_startLive());
  }

  Future<void> allowLocation() async {
    locating = true;
    notifyListeners();
    var granted = false;
    try {
      granted = await _locationService.ensureLocationPermission();
    } catch (_) {}
    locating = false;
    if (!granted) {
      locationPromptNeeded = false;
      locationFixUnavailable = true;
      locationPermissionMissing = true;
      checkingCoverage = false;
      try {
        await _prefsStore.setLocationPromptDismissed(true);
      } catch (_) {}
      notifyListeners();
      unawaited(_startLive());
      return;
    }
    try {
      await _prefsStore.setLocationPromptDismissed(true);
    } catch (_) {}
    locationPromptNeeded = false;
    locationFixUnavailable = false;
    locationPermissionMissing = false;
    checkingCoverage = true;
    notifyListeners();
    await _afterLocationGranted();
  }

  void skipPermissions() {
    locationPromptNeeded = false;
    locating = false;
    checkingCoverage = false;
    locationFixUnavailable = true;
    locationPermissionMissing = true;
    unawaited(_persistLocationPromptDismissed());
    notifyListeners();
    unawaited(_startLive());
  }

  Future<void> retryLocation() async {
    var permissionGranted = false;
    try {
      permissionGranted = await _locationService.hasLocationPermission();
    } catch (_) {}
    if (!permissionGranted) {
      locationFixUnavailable = false;
      locationPermissionMissing = true;
      locationPromptNeeded = true;
      notifyListeners();
      return;
    }

    locating = true;
    locationHintLoading = true;
    locationFixUnavailable = false;
    locationPermissionMissing = false;
    notifyListeners();
    Position? position;
    try {
      position =
          await _locationService.freshPosition() ??
          await _locationService.lastKnownPosition();
    } catch (_) {
      // Keep the map usable; the hint below offers an explicit retry.
    }
    locating = false;
    locationHintLoading = false;
    if (position == null) {
      locationFixUnavailable = true;
      notifyListeners();
      return;
    }
    locationFixUnavailable = false;
    _applyGps(position);
    notifyListeners();
    unawaited(_renamePickup(position.latitude, position.longitude));
  }

  Future<void> _persistLocationPromptDismissed() async {
    try {
      await _prefsStore.setLocationPromptDismissed(true);
    } catch (_) {}
  }

  void openMapPickerFor(LocationField field) {
    activeField = field;
    openMapPicker();
  }

  Future<void> _afterLocationGranted() async {
    locating = true;
    locationHintLoading = false;
    checkingCoverage = false;
    notifyListeners();

    // Prefer a fresh GPS fix (emulator Extended Controls / real device).
    // Fall back to OS last-known, then last cached fix — never a hardcoded city.
    Position? fresh;
    Position? last;
    try {
      fresh = await _locationService.freshPosition();
      last = fresh ?? await _locationService.lastKnownPosition();
    } catch (_) {
      // GPS/system-location errors must not leave the home screen in loading.
    }
    if (last != null) {
      locationFixUnavailable = false;
      locationPermissionMissing = false;
      _applyGps(last);
      locating = false;
      notifyListeners();
    } else {
      checkingCoverage = false;
      locating = false;
      locationFixUnavailable = true;
      notifyListeners();
    }
    unawaited(_startLive());
    unawaited(_locationService.requestNotifications());
    if (fresh != null) {
      locating = false;
      notifyListeners();
      if (_pickupFollowsGps) {
        unawaited(_renamePickup(fresh.latitude, fresh.longitude));
      }
    } else if (last != null) {
      unawaited(_refineFixAndName(last));
    }
  }

  Future<void> _renamePickup(double latitude, double longitude) async {
    final named = await _placesService.reverse(latitude, longitude);
    if (!_pickupFollowsGps) return;
    pickup = GeoPlace(
      name: named.name,
      subtitle: named.subtitle,
      latitude: latitude,
      longitude: longitude,
    );
    notifyListeners();
  }

  void _applyGps(Position position) {
    _lastFix = position;
    locationFixUnavailable = false;
    // GPS updates the live user marker, but only updates the pickup while the
    // passenger has not explicitly chosen a different pickup. In particular,
    // a late location/reverse-geocoding result must not re-enable GPS-follow
    // after the user has selected a point on the map.
    if (_pickupFollowsGps) {
      pickup = GeoPlace(
        name: pickup?.name ?? 'my_location',
        subtitle: pickup?.subtitle ?? '',
        latitude: position.latitude,
        longitude: position.longitude,
      );
    }
  }

  Future<void> _checkCurrentCoverage(Position position) async {
    _lastCoverageLocation = LatLng(position.latitude, position.longitude);
    _lastCoverageCheckAt = DateTime.now();
    final place = GeoPlace(
      name: 'my_location',
      subtitle: '',
      latitude: position.latitude,
      longitude: position.longitude,
    );
    await _evaluatePickupCoverage(place);
  }

  Future<bool> _evaluateCoverage(GeoPlace from, GeoPlace to) async {
    return _runCoverageCheck(
      () => _coverageApi.evaluate(
        pickup: LatLng(from.latitude, from.longitude),
        destination: LatLng(to.latitude, to.longitude),
      ),
    );
  }

  Future<bool> _evaluatePickupCoverage(GeoPlace place) async {
    return _runCoverageCheck(
      () => _coverageApi.checkPickup(
        location: LatLng(place.latitude, place.longitude),
      ),
    );
  }

  Future<bool> _runCoverageCheck(
    Future<CoverageDecision> Function() request,
  ) async {
    final requestGeneration = ++_coverageRequestGeneration;
    checkingCoverage = true;
    coverageError = null;
    notifyListeners();
    try {
      final decision = await request();
      if (requestGeneration != _coverageRequestGeneration) return false;
      coverageDecision = decision;
      checkingCoverage = false;
      notifyListeners();
      return decision.allowed;
    } catch (_) {
      if (requestGeneration != _coverageRequestGeneration) return false;
      coverageDecision = null;
      coverageError = 'coverage_check_failed';
      checkingCoverage = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> retryCoverage() async {
    final from = pickup;
    if (from == null) {
      coverageError = 'coverage_location_required';
      notifyListeners();
      return;
    }
    final to = dropoff;
    if (stage == RideStage.estimate && to != null) {
      loadingFareEstimate = true;
      fareEstimateError = null;
      await _checkCoverageThenLoadFare(from, to);
      return;
    }
    final allowed = to == null
        ? await _evaluatePickupCoverage(from)
        : await _evaluateCoverage(from, to);
    if (allowed) unawaited(_startLive());
  }

  Future<void> _checkCoverageThenLoadFare(GeoPlace from, GeoPlace to) async {
    // Coverage runs alongside the route/quote request already started by the
    // preview. Confirmation waits for both, without a blocking modal.
    _coverageRequestedForBooking = true;
    final allowed = await _evaluateCoverage(from, to);
    if (!_samePlace(from, pickup) || !_samePlace(to, dropoff)) {
      return;
    }
    if (!allowed) {
      if (coverageError == null) {
        loadingFareEstimate = false;
        stage = RideStage.preview;
        notifyListeners();
        return;
      }
    }
    // Route preview may still be fetching Google route + fare together.
    // Wait for that result rather than issuing a second estimate using the
    // temporary straight-line distance shown during loading.
    final routeRefresh = _routeRefreshFuture;
    if (loadingRoute && routeRefresh != null) await routeRefresh;
    if (!_samePlace(from, pickup) || !_samePlace(to, dropoff)) return;
    if (!_hasQuoteFor(from, to)) await _loadFareEstimate(from, to);
  }

  Future<void> _refineFixAndName(Position? last) async {
    locating = last == null;
    if (last == null) notifyListeners();
    final position = await _locationService.freshPosition() ?? last;
    if (position != null) {
      _applyGps(position);
      if (last == null ||
          _metersBetween(
                LatLng(last.latitude, last.longitude),
                LatLng(position.latitude, position.longitude),
              ) >=
              150) {
        unawaited(_checkCurrentCoverage(position));
      }
      locating = false;
      notifyListeners();
      if (!_pickupFollowsGps) return;
      final named = await _placesService.reverse(
        position.latitude,
        position.longitude,
      );
      if (!_pickupFollowsGps) return;
      pickup = GeoPlace(
        name: named.name,
        subtitle: named.subtitle,
        latitude: position.latitude,
        longitude: position.longitude,
      );
    }
    locating = false;
    notifyListeners();
  }

  Future<void> _startLive() async {
    if (_liveStarted) {
      await _refreshNearby();
      return;
    }
    _liveStarted = true;
    _wsSub = _realtime.messages.listen(_onRealtime);
    unawaited(_realtime.connect());
    await _realtime.subscribe('marketplace:presence');
    _interp?.cancel();
    _interp = Timer.periodic(const Duration(milliseconds: 250), (_) {
      _interpolate();
    });
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(_pingLocation());
    });
    _gpsSub?.cancel();
    _gpsSub = _locationService.positionStream().listen((position) {
      final firstFix = _lastFix == null;
      _gpsSpeedKmh = LocationService.speedKmh(position, _lastFix);

      // Stationary jitter & accuracy filter:
      if (!firstFix) {
        final last = _lastFix!;
        final driftM = _metersBetween(
          LatLng(last.latitude, last.longitude),
          LatLng(position.latitude, position.longitude),
        );
        // Ignore micro-drift when stationary (< 5 meters and speed < 1.8 km/h).
        if (driftM < 5.0 && _gpsSpeedKmh < 1.8) {
          return;
        }
        // Reject sudden inaccurate jumps (> 65m) when we already have a decent fix (< 35m).
        if (position.accuracy.isFinite &&
            position.accuracy > 65.0 &&
            last.accuracy < 35.0) {
          return;
        }
      }

      _lastFix = position;
      if (_pickupFollowsGps && firstFix) {
        _applyGps(position);
        _schedulePickupRename(position.latitude, position.longitude);
      } else if (_pickupFollowsGps) {
        _maybeResnapFromGps(position);
      }
      notifyListeners();
      unawaited(_pingLocation());
    }, onError: (_) {});
    await _refreshNearby();
    await _pingLocation();
    await _restoreActiveRide();
  }

  Future<void> _restoreActiveRide() async {
    final api = _tripApi;
    if (api == null) return;
    final active = await api.passengerActiveRide();
    if (active == null || active.rideId.isEmpty) return;

    liveRequestId = active.requestId.isEmpty ? null : active.requestId;
    liveRideId = active.rideId;
    liveRideStatus = active.status;
    driverTrackPoints = const [];
    agreedFare = active.fare;
    matchedDriver = MatchedDriver(
      name: active.driverName,
      plate: active.driverVehiclePlate,
      rating: active.driverRating,
      avatarUrl: active.driverAvatarUrl,
    );
    driverPhone = active.driverPhone;
    pickup = GeoPlace(
      name: active.fromName.isEmpty ? 'pickup_location' : active.fromName,
      latitude: active.from.latitude,
      longitude: active.from.longitude,
    );
    dropoff = GeoPlace(
      name: active.toName.isEmpty ? 'dropoff_location' : active.toName,
      latitude: active.to.latitude,
      longitude: active.to.longitude,
    );
    focusedDriverId = active.driverId.isEmpty
        ? focusedDriverId
        : active.driverId;
    stage = active.status == 'completed'
        ? RideStage.payment
        : RideStage.matched;
    await _realtime.subscribe('ride:${active.rideId}');
    _startEtaRefresh();
    await _refreshEta();
    if (dropoff != null && pickup != null) {
      unawaited(_refreshRoute());
    }
    notifyListeners();
  }

  Future<void> _pingLocation() async {
    final now = DateTime.now();
    final last = _lastLocationPingAt;
    if (_locationPingBusy ||
        (last != null && now.difference(last) < const Duration(seconds: 4))) {
      return;
    }
    final fix = _lastFix;
    final origin = pickup;
    final lat = fix?.latitude ?? origin?.latitude;
    final lng = fix?.longitude ?? origin?.longitude;
    if (lat == null || lng == null) return;
    _locationPingBusy = true;
    _lastLocationPingAt = now;
    final heading = (fix != null && fix.heading.isFinite && fix.heading >= 0)
        ? fix.heading
        : 0.0;
    try {
      await _geoApi.ping(
        lat: lat,
        lng: lng,
        headingDeg: heading,
        speedKmh: math.max(0, _gpsSpeedKmh),
        rideId: liveRideId ?? liveRequestId,
      );
    } finally {
      _locationPingBusy = false;
    }
  }

  void _maybeResnapFromGps(Position position) {
    final origin = pickup;
    if (origin == null) {
      _applyGps(position);
      _schedulePickupRename(position.latitude, position.longitude);
      return;
    }
    final point = LatLng(position.latitude, position.longitude);
    final labelOrigin =
        _lastPickupLabelPoint ?? LatLng(origin.latitude, origin.longitude);
    final metersFromLabel = _metersBetween(labelOrigin, point);
    // Keep the exact GPS coordinate even when the display label stays the
    // same. Reverse geocoding is only used to refresh the label occasionally.
    _applyGps(position);
    _maybeRecheckCoverage(position);
    if (metersFromLabel >= 120) {
      _schedulePickupRename(position.latitude, position.longitude);
    }
    _scheduleMovingRouteRefresh(point);
  }

  void _scheduleMovingRouteRefresh(LatLng currentPickup) {
    if (!_pickupFollowsGps ||
        dropoff == null ||
        (stage != RideStage.route &&
            stage != RideStage.preview &&
            stage != RideStage.estimate)) {
      return;
    }
    final routeOrigin = _lastRoutedPickup;
    if (routeOrigin == null ||
        _metersBetween(routeOrigin, currentPickup) < 100) {
      return;
    }

    _movingRouteDebounce?.cancel();
    _movingRouteDebounce = Timer(const Duration(seconds: 2), () {
      if (!_pickupFollowsGps || dropoff == null) return;
      if (stage != RideStage.route &&
          stage != RideStage.preview &&
          stage != RideStage.estimate) {
        return;
      }

      final from = pickup;
      final to = dropoff;
      if (from == null || to == null) return;
      final wasEstimating = stage == RideStage.estimate;
      if (wasEstimating) {
        // A moving pickup changes both route and fare; invalidate the old
        // quote immediately so it cannot be offered for a stale location.
        fareEstimate = null;
        offeredPrice = 0;
        loadingFareEstimate = true;
        fareEstimateError = null;
        notifyListeners();
      }
      unawaited(() async {
        await _refreshRoute();
        if (!wasEstimating || stage != RideStage.estimate || loadingRoute) {
          return;
        }
        final latestFrom = pickup;
        final latestTo = dropoff;
        if (latestFrom != null && latestTo != null) {
          await _checkCoverageThenLoadFare(latestFrom, latestTo);
        }
      }());
    });
  }

  void _maybeRecheckCoverage(Position position) {
    if (!_pickupFollowsGps ||
        checkingCoverage ||
        (stage != RideStage.route &&
            stage != RideStage.preview &&
            stage != RideStage.estimate)) {
      return;
    }
    final previous = _lastCoverageLocation;
    final checkedAt = _lastCoverageCheckAt;
    if (previous != null &&
        _metersBetween(
              previous,
              LatLng(position.latitude, position.longitude),
            ) <
            750) {
      return;
    }
    if (checkedAt != null &&
        DateTime.now().difference(checkedAt) < const Duration(seconds: 30)) {
      return;
    }
    // Coverage is now only checked at booking time — do not recheck on movement.
  }

  void _schedulePickupRename(double lat, double lng) {
    _nameDebounce?.cancel();
    final generation = ++_pickupNameGeneration;
    _lastPickupLabelPoint = LatLng(lat, lng);
    _nameDebounce = Timer(const Duration(milliseconds: 400), () async {
      if (!_pickupFollowsGps) return;
      final named = await _placesService.reverse(lat, lng);
      if (!_pickupFollowsGps || generation != _pickupNameGeneration) return;
      pickup = GeoPlace(
        name: named.name,
        subtitle: named.subtitle,
        latitude: lat,
        longitude: lng,
      );
      notifyListeners();
    });
  }

  Future<void> _refreshNearby() async {
    final origin =
        userPoint ??
        (pickup == null ? null : LatLng(pickup!.latitude, pickup!.longitude));
    if (origin == null) return;
    final drivers = await _geoApi.nearby(
      lat: origin.latitude,
      lng: origin.longitude,
    );
    _applyNearby(drivers);
    if (stage != RideStage.offering) {
      driversNotified = nearbyDrivers.length;
    }
    unawaited(_realtime.connect());
    await _realtime.syncDriverChannels(drivers.map((d) => d.id));
    await _refreshEta();
    notifyListeners();
  }

  void _applyNearby(List<LiveMapMarker> drivers) {
    final seen = <String>{};
    for (final driver in drivers) {
      seen.add(driver.id);
      final existing = _tracked[driver.id];
      if (existing == null) {
        _tracked[driver.id] = _TrackedDriver(
          id: driver.id,
          target: driver.point,
          display: driver.point,
          headingDeg: driver.headingDeg,
          speedKmh: driver.speedKmh,
        );
      } else {
        existing.target = driver.point;
        existing.headingDeg = driver.headingDeg;
        existing.speedKmh = driver.speedKmh;
      }
    }
    final assignedId = stage == RideStage.matched ? focusedDriverId : null;
    _tracked.removeWhere((id, _) => !seen.contains(id) && id != assignedId);
    _publishMarkers();
    if (focusedDriverId == null || !_tracked.containsKey(focusedDriverId)) {
      focusedDriverId = drivers.isEmpty ? null : drivers.first.id;
    }
  }

  void _publishMarkers() {
    nearbyDrivers = _tracked.values
        .map(
          (d) => LiveMapMarker(
            id: d.id,
            point: d.display,
            headingDeg: d.headingDeg,
            speedKmh: d.speedKmh,
          ),
        )
        .toList(growable: false);
  }

  void _interpolate() {
    if (_tracked.isEmpty) return;
    var changed = false;
    for (final driver in _tracked.values) {
      final next = _lerp(driver.display, driver.target, 0.32);
      if (next != driver.display) {
        driver.display = next;
        changed = true;
      }
    }
    if (!changed) return;
    _publishMarkers();
    notifyListeners();
  }

  void _onRealtime(RealtimeMessage message) {
    if (message.event == 'bid' && stage == RideStage.offering) {
      final requestId = '${message.data['requestId'] ?? ''}';
      if (requestId.isNotEmpty && requestId != liveRequestId) return;
      final raw = message.data['bid'];
      if (raw is! Map) return;
      final bid = RideBid.fromJson(
        Map<String, dynamic>.from(raw),
        requestId: requestId.isEmpty ? liveRequestId : requestId,
      );
      if (bid.bidId.isEmpty || bid.price <= 0) return;
      final updated = [
        ...counterOffers.where(
          (item) => item.bidId != bid.bidId && item.driverId != bid.driverId,
        ),
        bid,
      ]..sort(_bidRank);
      counterOffers = List.unmodifiable(updated);
      bidError = null;
      notifyListeners();
      return;
    }
    if (message.event == 'location') {
      if ('${message.data['role'] ?? ''}'.toLowerCase() != 'driver') {
        return;
      }
      final rideId = '${message.data['rideId'] ?? ''}';
      if (liveRideId != null &&
          liveRideId!.isNotEmpty &&
          rideId.isNotEmpty &&
          rideId != liveRideId) {
        return;
      }
      final id = (message.data['driverId'] ?? '').toString();
      final coords = message.data['coords'];
      if (id.isEmpty || coords is! List || coords.length < 2) return;
      final lat = (coords[0] as num?)?.toDouble();
      final lng = (coords[1] as num?)?.toDouble();
      if (lat == null || lng == null) return;
      if (rideId.isEmpty && !_isNearUser(LatLng(lat, lng))) {
        _tracked.remove(id);
        _publishMarkers();
        notifyListeners();
        return;
      }
      final existing = _tracked[id];
      final point = LatLng(lat, lng);
      if (stage == RideStage.matched &&
          (focusedDriverId == null || focusedDriverId == id)) {
        _appendDriverTrack(point);
      }
      final heading = (message.data['headingDeg'] as num?)?.toDouble() ?? 0;
      final speed = (message.data['speedKmh'] as num?)?.toDouble() ?? 0;
      if (existing == null) {
        _tracked[id] = _TrackedDriver(
          id: id,
          target: point,
          display: point,
          headingDeg: heading,
          speedKmh: speed,
        );
      } else {
        existing.target = point;
        existing.headingDeg = heading;
        existing.speedKmh = speed;
      }
      _publishMarkers();
      if (stage == RideStage.matched) unawaited(_refreshEta());
      notifyListeners();
      return;
    }
    if (message.event == 'presence') {
      if ('${message.data['role'] ?? 'driver'}'.toLowerCase() != 'driver') {
        return;
      }
      final id = '${message.data['driverId'] ?? ''}';
      final online = message.data['online'] == true;
      if (id.isEmpty || !online) {
        if (id.isNotEmpty) _tracked.remove(id);
        _publishMarkers();
        notifyListeners();
        return;
      }
      final coords = message.data['coords'];
      if (coords is! List || coords.length < 2) return;
      final lat = (coords[0] as num?)?.toDouble();
      final lng = (coords[1] as num?)?.toDouble();
      if (lat == null || lng == null) return;
      final point = LatLng(lat, lng);
      if (!_isNearUser(point)) {
        _tracked.remove(id);
        _publishMarkers();
        notifyListeners();
        return;
      }
      _upsertTracked(
        id: id,
        point: point,
        headingDeg: (message.data['headingDeg'] as num?)?.toDouble() ?? 0,
        speedKmh: (message.data['speedKmh'] as num?)?.toDouble() ?? 0,
      );
      unawaited(_realtime.subscribe('driver:$id'));
      notifyListeners();
      return;
    }
    if (message.event == 'eta') {
      final eventRideId = '${message.data['rideId'] ?? ''}';
      if (liveRideId != null &&
          liveRideId!.isNotEmpty &&
          eventRideId.isNotEmpty &&
          eventRideId != liveRideId) {
        return;
      }
      final minutes = (message.data['minutes'] as num?)?.toInt();
      final distance = (message.data['distanceKm'] as num?)?.toDouble();
      if (minutes != null || distance != null) {
        if (minutes != null) etaMinutes = minutes;
        if (distance != null && distance.isFinite) {
          etaDistanceKm = distance;
        }
        notifyListeners();
      }
      return;
    }
    if (message.event == 'matched' && stage == RideStage.offering) {
      final id = '${message.data['rideId'] ?? ''}';
      if (id.isNotEmpty) liveRideId = id;
      final driverId = '${message.data['driverId'] ?? ''}';
      final driverName = '${message.data['driverName'] ?? ''}';
      final vehiclePlate = '${message.data['vehiclePlate'] ?? ''}';
      final driverRating =
          (message.data['driverRating'] as num?)?.toDouble() ?? 0;
      final driverAvatarUrl = message.data['driverAvatarUrl']?.toString();
      driverPhone = '${message.data['driverPhone'] ?? driverPhone}'.trim();
      final fare = (message.data['fare'] as num?)?.toInt() ?? 0;
      final etaMin = (message.data['etaMin'] as num?)?.toInt() ?? 0;
      final distanceKm = (message.data['distanceKm'] as num?)?.toDouble() ?? 0;
      // Don't auto-match — add to the accepted offers list so the passenger
      // can choose which driver they want.
      if (driverId.isNotEmpty) {
        final acceptedBid = RideBid(
          bidId: id.isNotEmpty ? id : driverId,
          requestId: liveRequestId ?? '',
          driverId: driverId,
          price: fare > 0 ? fare : offeredPrice,
          isCounter: false,
          etaMin: etaMin,
          distanceKm: distanceKm,
          driverName: driverName,
          vehiclePlate: vehiclePlate,
          driverRating: driverRating,
          driverAvatarUrl: driverAvatarUrl,
          driverPhone: driverPhone,
        );
        final updated = [
          ...counterOffers.where((item) => item.driverId != driverId),
          acceptedBid,
        ]..sort(_bidRank);
        counterOffers = List.unmodifiable(updated);
        bidError = null;
        notifyListeners();
      }
      return;
    }
    if (message.event == 'status') {
      final eventRideId = '${message.data['rideId'] ?? ''}';
      if (liveRideId == null ||
          liveRideId!.isEmpty ||
          eventRideId != liveRideId) {
        return;
      }
      final status = '${message.data['status'] ?? ''}';
      if (!const {
        'matched',
        'en_route',
        'arrived',
        'in_progress',
        'completed',
      }.contains(status)) {
        if (status == 'cancelled') {
          resetToHome();
        }
        return;
      }
      if (status == 'arrived' && liveRideStatus != 'arrived') {
        driverArrivedNotice = true;
      }
      liveRideStatus = status;
      if (status == 'completed') {
        stage = RideStage.payment;
        _stopEtaRefresh();
        etaMinutes = null;
        etaDistanceKm = null;
      } else {
        stage = RideStage.matched;
        _startEtaRefresh();
        if (status == 'arrived') {
          etaMinutes = 0;
          etaDistanceKm = 0;
        }
        if (status == 'in_progress') {
          unawaited(_refreshRoute());
        }
      }
      notifyListeners();
      return;
    }
    if (message.event == 'dispatch' && stage == RideStage.offering) {
      final count = (message.data['candidateCount'] as num?)?.toInt();
      if (count != null) {
        driversNotified = count;
        lastOfferHadRiders = count > 0;
        notifyListeners();
      }
      return;
    }
    if (message.event == 'timeout' && stage == RideStage.offering) {
      final count = (message.data['candidateCount'] as num?)?.toInt();
      if (count != null) {
        lastOfferHadRiders = count > 0;
      }
      _offerTimedOut();
    }
  }

  bool _isNearUser(LatLng point) {
    final origin = userPoint;
    return origin != null && _metersBetween(origin, point) <= 3000;
  }

  /// Ranks bids by driver quality for the passenger marketplace list.
  ///
  /// Priority:
  ///   1. Rating — higher is better (weighted 60%)
  ///   2. ETA    — lower is better (weighted 30%)
  ///   3. Price  — lower is better for the passenger (weighted 10%)
  ///
  /// Drivers with no rating (0.0) go to the bottom since they are unproven.
  static int _bidRank(RideBid a, RideBid b) {
    double score(RideBid bid) {
      // Rating: scale 0–5 → 0–60 points. No rating → 0.
      final ratingScore = bid.driverRating > 0 ? bid.driverRating * 12.0 : 0;
      // ETA: 0 min = 30 pts, 10+ min = 0 pts. Clamped.
      final eta = bid.etaMin > 0 ? bid.etaMin : 10;
      final etaScore = ((10 - eta.clamp(0, 10)) / 10) * 30;
      // Price parity: passenger's perspective — accepted price (isCounter=false)
      // is neutral; counter offers that are higher lose points.
      final priceScore = bid.isCounter ? 0.0 : 10.0;
      return ratingScore + etaScore + priceScore;
    }

    // Higher score = better rank = appears first.
    return score(b).compareTo(score(a));
  }

  void _upsertTracked({
    required String id,
    required LatLng point,
    required double headingDeg,
    required double speedKmh,
  }) {
    final existing = _tracked[id];
    if (existing == null) {
      _tracked[id] = _TrackedDriver(
        id: id,
        target: point,
        display: point,
        headingDeg: headingDeg,
        speedKmh: speedKmh,
      );
      return;
    }
    existing.target = point;
    existing.headingDeg = headingDeg;
    existing.speedKmh = speedKmh;
  }

  void _appendDriverTrack(LatLng point) {
    final last = driverTrackPoints.isEmpty ? null : driverTrackPoints.last;
    if (last != null && _metersBetween(last, point) < 5) return;
    final next = [...driverTrackPoints, point];
    driverTrackPoints = List.unmodifiable(
      next.length > 300 ? next.sublist(next.length - 300) : next,
    );
  }

  Future<void> _refreshEta() async {
    final origin = pickup;
    final tracked = focusedDriverId == null ? null : _tracked[focusedDriverId!];
    final driver = tracked ?? (_tracked.isEmpty ? null : _tracked.values.first);
    final destination = liveRideStatus == 'in_progress' ? dropoff : origin;
    // If we have no driver position yet, keep the seeded ETA from the match
    // event rather than showing '—'. Clear only on arrived.
    if (destination == null || driver == null) {
      if (liveRideStatus == 'arrived') {
        etaMinutes = 0;
        etaDistanceKm = 0;
        notifyListeners();
      }
      return;
    }

    final requestGeneration = ++_etaRequestGeneration;
    final quote = await _geoApi.pickupEta(
      driver: driver.target,
      pickup: LatLng(destination.latitude, destination.longitude),
      speedKmh: driver.speedKmh > 1 ? driver.speedKmh : 22,
      rideId: liveRideId,
    );
    if (requestGeneration != _etaRequestGeneration || quote == null) return;
    etaMinutes = quote.minutes;
    etaDistanceKm = quote.distanceKm;
    notifyListeners();
  }

  int _etaRequestGeneration = 0;

  void _startEtaRefresh() {
    _etaTimer ??= Timer.periodic(const Duration(seconds: 4), (_) {
      if (stage == RideStage.matched && liveRideStatus != 'arrived') {
        unawaited(_refreshEta());
      }
    });
  }

  void _stopEtaRefresh() {
    _etaTimer?.cancel();
    _etaTimer = null;
    _etaRequestGeneration++;
  }

  int _searchGen = 0;
  int _pinGen = 0;
  LatLng? _mapViewportCenter;
  bool resolvingPin = false;

  void openSearch(LocationField field) {
    if (stage != RideStage.search) _stageBeforeSearch = stage;
    _searchGen++;
    _searchDebounce?.cancel();
    activeField = field;
    searchQuery = '';
    suggestions = const [];
    placeSearchFailed = false;
    searchingPlaces = true;
    stage = RideStage.search;
    notifyListeners();
    if (field == LocationField.dropoff) {
      unawaited(_loadRecentDestinations());
    } else {
      unawaited(_runPlaceSearch(''));
    }
  }

  void closeSearch() {
    _searchGen++;
    searchingPlaces = false;
    stage =
        _stageBeforeSearch ??
        (dropoff == null ? RideStage.route : RideStage.preview);
    _stageBeforeSearch = null;
    notifyListeners();
  }

  /// Handles logical back navigation inside the ride flow without popping
  /// the home route itself.
  bool handleSystemBack() {
    switch (stage) {
      case RideStage.search:
        closeSearch();
        return true;
      case RideStage.pickOnMap:
        closeMapPicker();
        return true;
      case RideStage.estimate:
        stage = RideStage.preview;
        notifyListeners();
        return true;
      case RideStage.preview:
        stage = RideStage.route;
        notifyListeners();
        return true;
      case RideStage.success:
        resetToHome();
        return true;
      case RideStage.route:
      case RideStage.offering:
      case RideStage.matched:
      case RideStage.payment:
        return false;
    }
  }

  void updateSearch(String query) {
    searchQuery = query;
    _searchDebounce?.cancel();
    placeSearchFailed = false;
    if (showingRecentDestinations) {
      _searchGen++;
      suggestions = recentDestinations;
      searchingPlaces = false;
      notifyListeners();
      if (recentDestinations.isEmpty) {
        unawaited(_loadRecentDestinations());
      }
      return;
    }
    _searchGen++;
    suggestions = const [];
    searchingPlaces = true;
    notifyListeners();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_runPlaceSearch(query));
    });
  }

  Future<void> _loadRecentDestinations() async {
    final gen = ++_searchGen;
    List<GeoPlace> places;
    try {
      places = await _recentPlacesStore.read(passengerId);
    } catch (_) {
      places = const [];
    }
    if (gen != _searchGen ||
        stage != RideStage.search ||
        activeField != LocationField.dropoff ||
        searchQuery.trim().isNotEmpty) {
      return;
    }
    recentDestinations = places;
    suggestions = places;
    placeSearchFailed = false;
    searchingPlaces = false;
    notifyListeners();
  }

  Future<void> clearRecentDestinations() async {
    try {
      await _recentPlacesStore.clear(passengerId);
    } catch (_) {
      // Keep search usable if secure local storage is temporarily unavailable.
    }
    recentDestinations = const [];
    if (showingRecentDestinations) suggestions = const [];
    notifyListeners();
  }

  Future<void> _runPlaceSearch(String query) async {
    final gen = ++_searchGen;
    searchingPlaces = suggestions.isEmpty;
    if (searchingPlaces) notifyListeners();
    List<String> countryCodes;
    try {
      countryCodes = await _coverageApi.enabledMarketCodes();
    } catch (_) {
      if (gen != _searchGen) return;
      suggestions = const [];
      placeSearchFailed = true;
      searchingPlaces = false;
      notifyListeners();
      return;
    }
    if (gen != _searchGen) return;
    if (countryCodes.isEmpty) {
      suggestions = const [];
      placeSearchFailed = false;
      searchingPlaces = false;
      notifyListeners();
      return;
    }
    final origin =
        userPoint ??
        (pickup == null ? null : LatLng(pickup!.latitude, pickup!.longitude));
    List<GeoPlace> results;
    try {
      results = await _placesService.search(
        query: query,
        latitude: origin?.latitude,
        longitude: origin?.longitude,
        countryCodes: countryCodes,
      );
    } catch (_) {
      if (gen != _searchGen) return;
      suggestions = const [];
      placeSearchFailed = true;
      searchingPlaces = false;
      notifyListeners();
      return;
    }
    if (gen != _searchGen) return;
    suggestions = results;
    placeSearchFailed = false;
    searchingPlaces = false;
    notifyListeners();
  }

  void retryPlaceSearch() => updateSearch(searchQuery);

  Future<void> choosePlace(GeoPlace place) async {
    _stageBeforeSearch = null;
    _coverageRequestedForBooking = false;
    final choosingPickup = activeField == LocationField.pickup;
    if (choosingPickup) {
      _pickupFollowsGps = false;
      pickup = place;
      stage = dropoff == null ? RideStage.route : RideStage.preview;
    } else {
      dropoff = place;
      stage = RideStage.preview;
      unawaited(_rememberRecentDestination(place));
    }
    pickCandidate = null;
    notifyListeners();
    await _refreshRoute();
  }

  Future<void> _rememberRecentDestination(GeoPlace place) async {
    try {
      await _recentPlacesStore.remember(passengerId, place);
    } catch (_) {
      // A local history write must never block booking or route selection.
    }
  }

  void openMapPicker() {
    _openedPickerFromSearch = stage == RideStage.search;
    _pinGen++;
    resolvingPin = false;
    pickCandidate = null;
    final initialPin = _mapViewportCenter ?? mapCenter;
    stage = RideStage.pickOnMap;
    notifyListeners();
    unawaited(pickOnMap(initialPin));
  }

  void updateMapViewportCenter(LatLng center) {
    _mapViewportCenter = center;
  }

  void closeMapPicker() {
    _pinGen++;
    resolvingPin = false;
    pickCandidate = null;
    stage = _openedPickerFromSearch ? RideStage.search : RideStage.route;
    notifyListeners();
  }

  Future<void> pickOnMap(LatLng point) async {
    final gen = ++_pinGen;
    resolvingPin = true;
    pickCandidate = GeoPlace(
      name: 'dropped_pin',
      subtitle: 'finding_address',
      latitude: point.latitude,
      longitude: point.longitude,
    );
    notifyListeners();
    final named = await _placesService.reverseFast(
      point.latitude,
      point.longitude,
    );
    if (gen != _pinGen) return;
    resolvingPin = false;
    pickCandidate = GeoPlace(
      name: (named?.name.trim().isNotEmpty ?? false)
          ? named!.name
          : 'dropped_pin',
      subtitle: named?.subtitle ?? '',
      latitude: point.latitude,
      longitude: point.longitude,
    );
    notifyListeners();
  }

  Future<void> confirmMapPick() async {
    final place = pickCandidate;
    if (place == null) return;
    await choosePlace(place);
  }

  void continueFromRoute() {
    if (dropoff == null) {
      openSearch(LocationField.dropoff);
      return;
    }
    startEstimate();
  }

  void startEstimate() {
    final from = pickup;
    final to = dropoff;
    if (from == null || to == null) return;
    stage = RideStage.estimate;
    offerTimer = Duration.zero;
    final quoteReady =
        _hasQuoteFor(from, to) && (fareEstimate?.suggestedPrice ?? 0) > 0;
    if (!quoteReady) {
      offeredPrice = 0;
      fareEstimate = null;
      fareEstimateError = null;
      loadingFareEstimate = true;
    } else {
      loadingFareEstimate = false;
    }
    notifyListeners();
    unawaited(_checkCoverageThenLoadFare(from, to));
  }

  Future<void> _loadFareEstimate(GeoPlace from, GeoPlace to) async {
    final repository = _pricingRepository;
    if (repository == null) {
      loadingFareEstimate = false;
      fareEstimateError = 'price_service_unavailable';
      notifyListeners();
      return;
    }
    try {
      final isRoadRoute = routeMethod.startsWith('google_routes_');
      final estimate = isRoadRoute
          ? await repository.estimate(
              from: LatLng(from.latitude, from.longitude),
              to: LatLng(to.latitude, to.longitude),
              roadDistanceKm: tripKm,
              routeDurationMin: tripDurationMin,
              vehicleType: 'boda',
            )
          : await repository.estimateOffline(
              roadDistanceKm: tripKm,
              routeDurationMin: tripDurationMin,
              vehicleType: 'boda',
            );
      if (!_samePlace(from, pickup) || !_samePlace(to, dropoff)) return;
      fareEstimate = estimate;
      offeredPrice = estimate.suggestedPrice;
      if (tripKm <= 0 && estimate.distanceKm > 0) {
        tripKm = estimate.distanceKm;
      }
      fareEstimateError = estimate.suggestedPrice > 0
          ? null
          : 'price_service_no_fare';
    } catch (_) {
      if (!_samePlace(from, pickup) || !_samePlace(to, dropoff)) return;
      offeredPrice = 0;
      fareEstimateError = 'could_not_load_current_fare';
    } finally {
      if (_samePlace(from, pickup) && _samePlace(to, dropoff)) {
        loadingFareEstimate = false;
        notifyListeners();
      }
    }
  }

  bool _samePlace(GeoPlace a, GeoPlace? b) {
    return b != null &&
        (a.latitude - b.latitude).abs() < 0.000001 &&
        (a.longitude - b.longitude).abs() < 0.000001;
  }

  bool _hasQuoteFor(GeoPlace from, GeoPlace to) =>
      _samePlace(from, _quotedPickup) &&
      _samePlace(to, _quotedDropoff) &&
      (fareEstimate?.suggestedPrice ?? 0) > 0;

  void adjustPrice(int delta) {
    if (stage != RideStage.estimate ||
        loadingFareEstimate ||
        offeredPrice <= 0) {
      return;
    }
    offeredPrice = FarePolicy.normalize(
      offeredPrice + delta,
      minimum: fareEstimate?.minPrice ?? FarePolicy.minRwf,
      maximum: fareEstimate?.maxPrice ?? FarePolicy.maxRwf,
    );
    notifyListeners();
  }

  void retryFareEstimate() {
    if (loadingFareEstimate ||
        pickup == null ||
        dropoff == null ||
        (stage == RideStage.offering && hasAcceptedOffer)) {
      return;
    }
    startEstimate();
  }

  Future<void> confirmOffer() async {
    if (fareEstimate?.isProvisional == true) {
      final from = pickup;
      final to = dropoff;
      if (from == null || to == null) return;
      loadingFareEstimate = true;
      fareEstimateError = null;
      notifyListeners();
      await _refreshRoute();
      if (!routeMethod.startsWith('google_routes_')) {
        loadingFareEstimate = false;
        fareEstimateError = 'connect_to_confirm_offer';
        notifyListeners();
        return;
      }
      final refreshedFrom = pickup;
      final refreshedTo = dropoff;
      if (refreshedFrom == null || refreshedTo == null) return;
      await _checkCoverageThenLoadFare(refreshedFrom, refreshedTo);
      if (fareEstimate?.isProvisional == true || loadingFareEstimate) {
        fareEstimateError = 'connect_to_confirm_offer';
        notifyListeners();
        return;
      }
    }
    if (checkingCoverage ||
        coverageError != null ||
        coverageDecision?.allowed == false) {
      return;
    }
    if (loadingFareEstimate || offeredPrice <= 0) {
      fareEstimateError = 'wait_for_current_fare';
      notifyListeners();
      return;
    }
    stage = RideStage.offering;
    counterOffers = const [];
    bidError = null;
    agreedFare = 0;
    lastOfferMissed = false;
    driversNotified = 0;
    lastOfferHadRiders = false;
    _ticker?.cancel();
    offerTimer = Duration.zero;
    _matchTimer?.cancel();
    notifyListeners();
    final api = _tripApi;
    final from = pickup;
    final to = dropoff;
    if (api == null || from == null || to == null) {
      return;
    }
    try {
      final created = await api.createRequest(
        pickup: from,
        dropoff: to,
        offeredPrice: offeredPrice,
        suggestedPrice: fareEstimate?.suggestedPrice ?? offeredPrice,
        maximumFareRwf: fareEstimate?.maxPrice,
        passengerName: passengerName,
      );
      liveRequestId = created.requestId;
      if (created.offeredPrice > 0) {
        offeredPrice = created.offeredPrice;
      }
      driversNotified = created.candidateCount;
      lastOfferHadRiders = created.candidateCount > 0;
      if (created.offerTtlSec > 0) {
        _startTimer(Duration(seconds: created.offerTtlSec));
      }
      notifyListeners();
      if (liveRequestId != null && liveRequestId!.isNotEmpty) {
        await _realtime.subscribe('request:$liveRequestId');
      }
    } catch (error) {
      stage = _applyRejectedCoverage(error)
          ? RideStage.preview
          : RideStage.estimate;
      notifyListeners();
    }
  }

  bool _applyRejectedCoverage(Object error) {
    if (error is! DioException || error.response?.data is! Map) return false;
    final payload = Map<String, dynamic>.from(error.response!.data as Map);
    final rawDecision = payload['coverage'];
    if (rawDecision is Map) {
      coverageDecision = CoverageDecision.fromJson(
        Map<String, dynamic>.from(rawDecision),
      );
      coverageError = null;
      checkingCoverage = false;
      return true;
    }
    if (payload['error'] == 'coverage_unavailable') {
      coverageDecision = null;
      coverageError = 'coverage_check_failed';
      checkingCoverage = false;
      return true;
    }
    return false;
  }

  Future<void> acceptCounterOffer(RideBid bid) async {
    final requestId = liveRequestId;
    final api = _tripApi;
    if (bidBusy || requestId == null || requestId.isEmpty || api == null) {
      return;
    }
    bidBusy = true;
    bidError = null;
    notifyListeners();
    try {
      final assignment = await api.acceptBid(
        requestId: requestId,
        bidId: bid.bidId,
        driverName: bid.driverName,
        vehiclePlate: bid.vehiclePlate,
        driverRating: bid.driverRating,
      );
      final driverId = assignment.driverId.isEmpty
          ? bid.driverId
          : assignment.driverId;
      agreedFare = assignment.fare > 0 ? assignment.fare : bid.price;
      liveRideId = assignment.rideId.isEmpty ? liveRideId : assignment.rideId;
      liveRideStatus = 'matched';
      matchedDriver = MatchedDriver(
        name: assignment.driverName.isNotEmpty
            ? assignment.driverName
            : (bid.driverName.isNotEmpty ? bid.driverName : bid.driverLabel),
        plate: assignment.vehiclePlate.isNotEmpty
            ? assignment.vehiclePlate
            : bid.vehiclePlate,
        rating: assignment.driverRating > 0
            ? assignment.driverRating
            : bid.driverRating,
        avatarUrl: assignment.driverAvatarUrl ?? bid.driverAvatarUrl,
      );
      driverPhone = assignment.driverPhone.isNotEmpty
          ? assignment.driverPhone
          : bid.driverPhone;
      // Seed ETA from the bid data the passenger just chose.
      if (bid.etaMin > 0) etaMinutes = bid.etaMin;
      if (bid.distanceKm > 0) etaDistanceKm = bid.distanceKm;
      counterOffers = const [];
      unawaited(_realtime.unsubscribe('request:$requestId'));
      showMatch(driverId: driverId, fare: agreedFare);
    } catch (_) {
      bidError = 'offer_no_longer_available';
      counterOffers = counterOffers
          .where((item) => item.bidId != bid.bidId)
          .toList(growable: false);
      notifyListeners();
    } finally {
      bidBusy = false;
      notifyListeners();
    }
  }

  Future<void> counterBack(RideBid bid, int price) async {
    final requestId = liveRequestId;
    final api = _tripApi;
    if (bidBusy || requestId == null || requestId.isEmpty || api == null) {
      return;
    }
    bidBusy = true;
    bidError = null;
    notifyListeners();
    try {
      await api.counterBid(
        requestId: requestId,
        bidId: bid.bidId,
        price: FarePolicy.normalize(price),
      );
      counterOffers = counterOffers
          .where((item) => item.bidId != bid.bidId)
          .toList(growable: false);
      bidError = 'counter_sent_passenger';
    } catch (_) {
      bidError = 'could_not_send_counter';
    } finally {
      bidBusy = false;
      notifyListeners();
    }
  }

  Future<void> rejectCounterOffer(RideBid bid) async {
    final requestId = liveRequestId;
    final api = _tripApi;
    if (bidBusy || requestId == null || requestId.isEmpty || api == null) {
      return;
    }
    bidBusy = true;
    bidError = null;
    notifyListeners();
    try {
      await api.rejectBid(requestId: requestId, bidId: bid.bidId);
      counterOffers = counterOffers
          .where((item) => item.bidId != bid.bidId)
          .toList(growable: false);
    } catch (_) {
      bidError = 'could_not_remove_offer';
    } finally {
      bidBusy = false;
      notifyListeners();
    }
  }

  void showMatch({String? driverId, int? fare}) {
    stage = RideStage.matched;
    liveRideStatus = 'matched';
    driverTrackPoints = const [];
    if (fare != null && fare > 0) agreedFare = fare;
    _ticker?.cancel();
    _matchTimer?.cancel();
    if (driverId != null && driverId.isNotEmpty) {
      focusedDriverId = driverId;
    } else if (_tracked.isNotEmpty) {
      focusedDriverId = _tracked.keys.first;
    }
    counterOffers = const [];
    final rideId = liveRideId;
    if (rideId != null && rideId.isNotEmpty) {
      unawaited(_realtime.subscribe('ride:$rideId'));
    }
    _startEtaRefresh();
    unawaited(_refreshEta());
    if (dropoff != null && pickup != null && routePoints.length < 2) {
      unawaited(_refreshRoute());
    }
    notifyListeners();
  }

  void goToPayment() {
    stage = RideStage.payment;
    notifyListeners();
  }

  /// Opens a support ticket for the current ride (or general help).
  /// Returns the ticket id on success, or null if support is unavailable / failed.
  Future<String?> requestHelp({
    required String subject,
    String? body,
    String category = 'ride',
  }) async {
    final api = _supportApi;
    if (api == null) return null;
    try {
      final created = await api.createTicket(
        subject: subject.trim(),
        body: body?.trim(),
        rideId: liveRideId ?? liveRequestId,
        category: category,
        userName: passengerName.isEmpty ? null : passengerName,
      );
      final id = created.ticketId.trim();
      return id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  void selectPayment(String method) {
    paymentMethod = method;
    notifyListeners();
  }

  void confirmPayment() {
    if (tripKm <= 0 && pickup != null && dropoff != null) {
      tripKm = _routingService.kilometers(pickup!, dropoff!) * 1.25;
    }
    final now = DateTime.now();
    final yy = (now.year % 100).toString().padLeft(2, '0');
    final body =
        '${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
    recordNumber = 'RDN-$yy-${body.substring(0, 6)}';
    stage = RideStage.success;
    notifyListeners();
  }

  void setRating(int value) {
    rating = value;
    notifyListeners();
  }

  void setRatingComment(String value) {
    ratingComment = value;
    notifyListeners();
  }

  Future<String?> createTripShareLink() async {
    final rideId = liveRideId;
    final api = _tripApi;
    if (sharingTrip || rideId == null || rideId.isEmpty || api == null) {
      return null;
    }
    sharingTrip = true;
    shareError = null;
    notifyListeners();
    try {
      return await api.createShareLink(rideId);
    } catch (_) {
      shareError = 'could_not_create_share_link';
      return null;
    } finally {
      sharingTrip = false;
      notifyListeners();
    }
  }

  Future<bool> triggerSos() async {
    final rideId = liveRideId;
    final api = _tripApi;
    if (sosBusy || rideId == null || rideId.isEmpty || api == null) {
      return false;
    }
    sosBusy = true;
    sosError = null;
    notifyListeners();
    try {
      await api.triggerSos(rideId, location: userPoint);
      return true;
    } catch (_) {
      sosError = 'could_not_send_sos';
      return false;
    } finally {
      sosBusy = false;
      notifyListeners();
    }
  }

  void clearDriverArrivedNotice() {
    driverArrivedNotice = false;
  }

  Future<void> submitRating() async {
    final rideId = liveRideId;
    final api = _tripApi;
    if (rideId == null || rideId.isEmpty || api == null || rating < 1) return;
    ratingBusy = true;
    ratingError = null;
    sharingTrip = false;
    shareError = null;
    notifyListeners();
    try {
      await api.rateRide(rideId, rating: rating, comment: ratingComment);
      resetToHome();
    } catch (_) {
      ratingError = 'could_not_submit_rating';
      ratingBusy = false;
      notifyListeners();
    }
  }

  void resetToHome() {
    driverArrivedNotice = false;
    final rideId = liveRideId;
    if (rideId != null && rideId.isNotEmpty) {
      unawaited(_realtime.unsubscribe('ride:$rideId'));
    }
    _ticker?.cancel();
    _matchTimer?.cancel();
    _stopEtaRefresh();
    dropoff = null;
    pickCandidate = null;
    routePoints = const [];
    routeAlternatives = const [];
    routeSteps = const [];
    driverTrackPoints = const [];
    offeredPrice = 0;
    fareEstimate = null;
    loadingFareEstimate = false;
    fareEstimateError = null;
    agreedFare = 0;
    counterOffers = const [];
    bidError = null;
    rating = 0;
    ratingComment = '';
    ratingBusy = false;
    ratingError = null;
    paymentMethod = 'Cash';
    searchQuery = '';
    recordNumber = '';
    tripKm = 0;
    tripDurationMin = 0;
    etaMinutes = null;
    etaDistanceKm = null;
    routeMethod = '';
    liveRequestId = null;
    liveRideId = null;
    liveRideStatus = '';
    matchedDriver = null;
    driverPhone = '';
    focusedDriverId = null;
    _pickupFollowsGps = true;
    stage = RideStage.route;
    notifyListeners();
    unawaited(_refreshNearby());
  }

  Future<void> rebook({
    required GeoPlace pickup,
    required GeoPlace dropoff,
  }) async {
    this.pickup = pickup;
    this.dropoff = dropoff;
    pickCandidate = null;
    locationPromptNeeded = false;
    locating = false;
    _pickupFollowsGps = false;
    stage = RideStage.preview;
    notifyListeners();
    await _startLive();
    await _refreshRoute();
  }

  Future<List<CancellationReason>> cancellationReasons() async {
    final api = _tripApi;
    if (api == null) return defaultCancellationReasons('passenger');
    return api.cancellationReasons(actor: 'passenger');
  }

  void cancelRide({String? reasonCode, String? reasonLabel, String? note}) {
    _ticker?.cancel();
    _matchTimer?.cancel();
    _stopEtaRefresh();
    unawaited(
      _cancelLiveRequest(
        reasonCode: reasonCode,
        reasonLabel: reasonLabel,
        note: note,
      ),
    );
    dropoff = null;
    pickCandidate = null;
    routePoints = const [];
    routeAlternatives = const [];
    routeSteps = const [];
    driverTrackPoints = const [];
    _pickupFollowsGps = true;
    lastOfferMissed = false;
    lastOfferHadRiders = false;
    stage = RideStage.route;
    notifyListeners();
  }

  void _offerTimedOut() {
    if (stage != RideStage.offering) return;
    lastOfferMissed = true;
    unawaited(_cancelLiveRequest());
    _ticker?.cancel();
    offerTimer = Duration.zero;
    counterOffers = const [];
    bidError = null;
    stage = RideStage.estimate;
    offerTimer = Duration.zero;
    notifyListeners();
  }

  Future<void> _cancelLiveRequest({
    String? reasonCode,
    String? reasonLabel,
    String? note,
  }) async {
    final id = liveRequestId;
    final api = _tripApi;
    liveRequestId = null;
    liveRideId = null;
    if (id == null || id.isEmpty || api == null) return;
    unawaited(_realtime.unsubscribe('request:$id'));
    try {
      await api.cancelRequest(
        id,
        reasonCode: reasonCode,
        reasonLabel: reasonLabel,
        note: note,
      );
    } catch (_) {}
  }

  Future<void> _refreshRoute() {
    final refresh = _refreshRouteWork();
    _routeRefreshFuture = refresh;
    return refresh;
  }

  Future<void> _refreshRouteWork() async {
    final from = pickup;
    final to = dropoff;
    if (from == null || to == null) {
      _routeGen++;
      _routingService.cancelInFlight();
      routePoints = const [];
      routeAlternatives = const [];
      routeSteps = const [];
      tripKm = 0;
      tripDurationMin = 0;
      routeMethod = '';
      notifyListeners();
      return;
    }

    final gen = ++_routeGen;
    final shouldFetchFare =
        stage == RideStage.preview || stage == RideStage.estimate;
    _quotedPickup = null;
    _quotedDropoff = null;
    if (shouldFetchFare) {
      fareEstimate = null;
      offeredPrice = 0;
      fareEstimateError = null;
      loadingFareEstimate = true;
    }
    _lastRoutedPickup = LatLng(from.latitude, from.longitude);

    // Soft ETA numbers for the sheet only — never draw a straight-line
    // provisional polyline (that flashes before OSRM finishes).
    final quick = _routingService.estimateQuick(from, to);
    loadingRoute = true;
    tripKm = quick.distanceKm;
    tripDurationMin = quick.durationMin;
    routeMethod = '';
    routePoints = const [];
    routeAlternatives = const [];
    routeSteps = const [];
    notifyListeners();

    try {
      late RouteResult result;
      if (shouldFetchFare && _pricingRepository != null) {
        try {
          final quote = await _routingService.quote(from, to);
          result = quote.route;
          if (gen != _routeGen ||
              !_samePlace(from, pickup) ||
              !_samePlace(to, dropoff)) {
            return;
          }
          fareEstimate = quote.fare;
          offeredPrice = quote.fare.suggestedPrice;
          loadingFareEstimate = false;
          fareEstimateError = quote.fare.suggestedPrice > 0
              ? null
              : 'price_service_no_fare';
          _quotedPickup = from;
          _quotedDropoff = to;
          unawaited(_pricingRepository.cacheAuthoritativeEstimate(quote.fare));
        } catch (error) {
          if (error is DioException && CancelToken.isCancel(error)) rethrow;
          if (gen != _routeGen) return;
          // Keep the map route usable while the combined quote endpoint is
          // being deployed or if fare pricing is temporarily unavailable.
          result = await _routingService.route(from, to);
        }
      } else {
        result = await _routingService.route(from, to);
      }
      if (gen != _routeGen) return;
      // RoutingService sorts by duration and returns the fastest route first.
      // Use it automatically; retain alternatives for map context only.
      routePoints = result.points;
      routeAlternatives = result.alternatives;
      routeSteps = result.steps;
      tripKm = result.distanceKm;
      tripDurationMin = result.durationMin;
      routeMethod = result.method;
    } catch (_) {
      if (gen != _routeGen) return;
      // Do not draw a fabricated straight line as if it were a road route.
      routePoints = const [];
      routeAlternatives = const [];
      routeSteps = quick.steps;
      routeMethod = '';
      tripKm = 0;
      tripDurationMin = 0;
    }
    if (gen != _routeGen) return;
    loadingRoute = false;
    if (shouldFetchFare &&
        !_hasQuoteFor(from, to) &&
        fareEstimate == null &&
        stage == RideStage.estimate) {
      if (routeMethod.startsWith('google_routes_')) {
        unawaited(_loadFareEstimate(from, to));
      } else {
        loadingFareEstimate = false;
        fareEstimateError = 'connect_to_confirm_offer';
      }
    } else if (shouldFetchFare && fareEstimate == null) {
      loadingFareEstimate = false;
    }
    notifyListeners();
    unawaited(_refreshNearby());
  }

  void _startTimer(Duration duration) {
    offerTimer = duration;
    offerTtlTotal = duration;
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (offerTimer.inSeconds <= 1) {
        timer.cancel();
        offerTimer = Duration.zero;
        if (stage == RideStage.offering) {
          _offerTimedOut();
          return;
        }
        notifyListeners();
        return;
      }
      offerTimer -= const Duration(seconds: 1);
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _routingService.cancelInFlight();
    _ticker?.cancel();
    _matchTimer?.cancel();
    _searchDebounce?.cancel();
    _movingRouteDebounce?.cancel();
    _interp?.cancel();
    _pingTimer?.cancel();
    _stopEtaRefresh();
    unawaited(_gpsSub?.cancel());
    unawaited(_wsSub?.cancel());
    _nameDebounce?.cancel();
    super.dispose();
  }
}

LatLng _lerp(LatLng a, LatLng b, double t) {
  return LatLng(
    a.latitude + (b.latitude - a.latitude) * t,
    a.longitude + (b.longitude - a.longitude) * t,
  );
}

double _metersBetween(LatLng a, LatLng b) {
  const earth = 6371000.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final x =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(a.latitude * math.pi / 180) *
          math.cos(b.latitude * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * earth * math.asin(math.sqrt(x));
}

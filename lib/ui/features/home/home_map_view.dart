import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart';

import '../../core/providers/session_providers.dart';
import '../../core/theme/ridons_colors.dart';
import '../../../data/services/location_service.dart';
import '../../../data/services/compass_service.dart';
import '../../../data/services/places_service.dart';
import '../../../data/services/routing_service.dart';
import '../../../domain/models/geo_place.dart';
import '../../../domain/models/ride_stage.dart';
import '../notifications/notification_inbox_view.dart';
import '../../core/widgets/map_marker_info_sheet.dart';
import '../../core/widgets/ridons_notice.dart';
import '../../core/widgets/ridons_notification_bell.dart';
import '../../core/widgets/ridons_map_view.dart';
import '../../core/widgets/google_map_marker_factory.dart';
import '../../core/widgets/ridons_trip_sheet.dart';
import 'view_models/home_map_view_model.dart';
import 'widgets/ride_flow_panels.dart';
import 'widgets/coverage_status_sheet.dart';

/// Passenger home: Google Maps, route request, offer, match, manual payment.
class HomeMapView extends ConsumerStatefulWidget {
  const HomeMapView({super.key});

  @override
  ConsumerState<HomeMapView> createState() => HomeMapViewState();
}

class HomeMapViewState extends ConsumerState<HomeMapView> {
  late final HomeMapViewModel _viewModel;
  final CompassService _compassService = CompassService();
  final RidonsMapController _mapController = RidonsMapController();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  final Completer<void> _mapReadyCompleter = Completer<void>();
  List<LatLng> _fittedRoute = const [];
  List<LatLng>? _pendingRoutePresentation;
  var _routePresentationRunning = false;
  var _routeAnimationEnabled = true;
  gmaps.BitmapDescriptor? _pickerMarkerIcon;
  gmaps.BitmapDescriptor? _passengerMarkerIcon;
  gmaps.BitmapDescriptor? _driverMarkerIcon;
  gmaps.BitmapDescriptor? _assignedDriverMarkerIcon;
  gmaps.BitmapDescriptor? _pickupMarkerIcon;
  gmaps.BitmapDescriptor? _dropoffMarkerIcon;
  Map<String, gmaps.BitmapDescriptor> _etaMarkerIcons = const {};
  String? _etaMarkerSignature;
  bool? _isDarkTheme;
  var _didCenterOnGps = false;
  var _followLocation = true;
  var _previewedRouteIndex = 0;
  var _mapReady = false;
  RideStage? _sheetStage;
  var _sheetHasDropoff = false;
  var _sheetCollapsed = false;
  var _sheetFraction = 0.34;

  @override
  void initState() {
    super.initState();
    _viewModel = HomeMapViewModel(
      locationService: LocationService(),
      placesService: PlacesService(apiClient: ref.read(apiClientProvider)),
      // Share the authenticated gateway client so route/quote requests carry
      // the same session and refresh behavior as the rest of booking.
      routingService: RoutingService(dio: ref.read(apiClientProvider).dio),
      geoApi: ref.read(geoApiProvider),
      realtime: ref.read(realtimeClientProvider),
      coverageApi: ref.read(coverageApiProvider),
      prefsStore: ref.read(prefsStoreProvider),
      tripApi: ref.read(tripApiProvider),
      pricingRepository: ref.read(pricingRepositoryProvider),
      supportApi: ref.read(supportApiProvider),
      passengerName:
          ref.read(authSessionProvider).asData?.value?.user.displayName ?? '',
      passengerId: ref.read(authSessionProvider).asData?.value?.user.id ?? '',
    )..addListener(_onViewModel);
    _sheetController.addListener(_onSheetMoved);
    _viewModel.bootstrap();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_isDarkTheme == isDark) return;
    _isDarkTheme = isDark;
    _etaMarkerSignature = null;
    unawaited(_loadMapMarkerIcons(isDark: isDark));
  }

  Future<void> _loadMapMarkerIcons({required bool isDark}) async {
    final icons = await Future.wait([
      GoogleMapMarkerFactory.passenger(),
      GoogleMapMarkerFactory.driver(),
      GoogleMapMarkerFactory.driver(assigned: true),
      GoogleMapMarkerFactory.endpoint(
        color: isDark ? Colors.white : RidonsColors.navy,
        centerColor: isDark ? RidonsColors.navy : Colors.white,
      ),
      GoogleMapMarkerFactory.endpoint(color: RidonsColors.primary),
    ]);
    if (!mounted || _isDarkTheme != isDark) return;
    setState(() {
      _passengerMarkerIcon = icons[0];
      _driverMarkerIcon = icons[1];
      _assignedDriverMarkerIcon = icons[2];
      _pickupMarkerIcon = icons[3];
      _dropoffMarkerIcon = icons[4];
      _pickerMarkerIcon = icons[4];
    });
    _refreshEtaMarkerIcons();
  }

  void _refreshEtaMarkerIcons() {
    final routes = [
      ..._viewModel.routeAlternatives,
    ];
    final signature = routes
        .map((route) =>
            '${route.durationMin}:${route.distanceKm.toStringAsFixed(1)}')
        .join('|');
    final mainSignature =
        '${_viewModel.tripDurationMin}:${_viewModel.tripKm.toStringAsFixed(1)}';
    final dark = _isDarkTheme ?? false;
    final nextSignature = '$mainSignature|$signature|dark=$dark';
    if (_etaMarkerSignature == nextSignature || _viewModel.routePoints.length < 2) {
      return;
    }
    _etaMarkerSignature = nextSignature;
    final futures = <Future<gmaps.BitmapDescriptor>>[
      GoogleMapMarkerFactory.etaBadge(
        eta: _viewModel.tripEtaLabel,
        dark: dark,
      ),
      for (var i = 0; i < routes.length; i++)
        GoogleMapMarkerFactory.etaBadge(
          eta: '${routes[i].durationMin} min',
          alternative: true,
          dark: dark,
        ),
    ];
    unawaited(() async {
      final icons = await Future.wait(futures);
      if (!mounted || _etaMarkerSignature != nextSignature) return;
      setState(() {
        _etaMarkerIcons = {
          'route-eta-0': icons[0],
          for (var i = 0; i < routes.length; i++)
            'route-eta-${i + 1}': icons[i + 1],
        };
      });
    }());
  }

  Future<void> rebookReverse({
    required GeoPlace pickup,
    required GeoPlace dropoff,
  }) {
    return _viewModel.rebook(pickup: pickup, dropoff: dropoff);
  }

  void _onViewModel() {
    _refreshEtaMarkerIcons();
    if (_viewModel.driverArrivedNotice) {
      _viewModel.clearDriverArrivedNotice();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        RidonsNotice.info(context, 'driver_has_arrived');
      });
    }
    _centerOnGpsIfNeeded();

    final route = _viewModel.routePoints;
    if (route.length >= 2 && !_sameRoute(route, _fittedRoute)) {
      _previewedRouteIndex = 0;
      _fittedRoute = List<LatLng>.from(route);
      if (_isRoutePlanningStage) {
        _queueRoutePresentation(route);
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _viewModel.routePoints.length < 2) return;
          _fitRouteCamera(_viewModel.routePoints);
        });
      }
    } else if (route.length < 2 && _fittedRoute.isNotEmpty) {
      _fittedRoute = const [];
    }
    _maybeResizeSheet();
  }

  bool get _isRoutePlanningStage =>
      _viewModel.stage == RideStage.route ||
      _viewModel.stage == RideStage.preview ||
      _viewModel.stage == RideStage.estimate;

  void _queueRoutePresentation(List<LatLng> route) {
    _pendingRoutePresentation = List<LatLng>.from(route);
    _routeAnimationEnabled = false;
    // The route-stage sheet normally expands when the stage changes. Mark it
    // handled here so it can collapse first and remain out of the map's way.
    _sheetStage = _viewModel.stage;
    _sheetHasDropoff = _viewModel.dropoff != null;
    if (_routePresentationRunning) return;

    _routePresentationRunning = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_presentQueuedRoutes());
    });
  }

  Future<void> _presentQueuedRoutes() async {
    while (mounted && _pendingRoutePresentation != null) {
      final route = _pendingRoutePresentation!;
      _pendingRoutePresentation = null;

      // Hide route polylines, then sequence sheet, camera, and route reveal.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) break;
      await _collapseSheetForRoute();
      if (!mounted) break;
      if (_pendingRoutePresentation != null ||
          !_sameRoute(route, _viewModel.routePoints)) {
        continue;
      }

      if (!_mapReady) await _mapReadyCompleter.future;
      if (!mounted) break;
      await _fitRouteCamera(route);
      if (!mounted) break;
      if (_pendingRoutePresentation != null ||
          !_sameRoute(route, _viewModel.routePoints)) {
        continue;
      }

      setState(() {
        _routeAnimationEnabled = true;
        _sheetStage = _viewModel.stage;
        _sheetHasDropoff = _viewModel.dropoff != null;
      });
    }
    _routePresentationRunning = false;
  }

  Future<void> _collapseSheetForRoute() async {
    if (!_sheetController.isAttached ||
        _sheetController.size <= _sheetMinSize + 0.02) {
      return;
    }
    try {
      await _sheetController.animateTo(
        _sheetMinSize,
        duration: (MediaQuery.maybeOf(context)?.disableAnimations ?? false)
            ? Duration.zero
            : const Duration(milliseconds: 320),
        curve: Curves.easeInOutCubic,
      );
    } catch (_) {
      // A user drag can interrupt the sheet animation; continue with the map
      // presentation using the sheet's current extent.
    }
  }

  Future<void> _fitRouteCamera(List<LatLng> points) async {
    if (points.length < 2) return;
    try {
      await _mapController.fitPoints(
        points,
        // fitPoints maps this to a uniform Google Maps bounds inset. Keep it
        // compact so the camera doesn't zoom farther out than the route needs.
        const EdgeInsets.all(64),
      );
    } catch (_) {}
  }

  void _fitRoute() {
    final points = _viewModel.routePoints;
    if (points.length < 2) return;
    try {
      _mapController.fitPoints(
        points,
        const EdgeInsets.all(80),
      );
    } catch (_) {}
  }

  void _centerOnGpsIfNeeded() {
    if (!_mapReady || _didCenterOnGps) return;
    if (_viewModel.routePoints.length >= 2) return;
    if (!_viewModel.hasGpsFix) return;
    final you = _viewModel.userPoint;
    if (you == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _didCenterOnGps) return;
      _moveTo(you);
      _didCenterOnGps = true;
    });
  }

  void _recenterOnYou() {
    final you = _viewModel.userPoint;
    if (you == null) {
      _viewModel.allowLocation();
      return;
    }
    if (!_followLocation) {
      setState(() => _followLocation = true);
    }
    _moveTo(you);
    _didCenterOnGps = true;
  }

  void _pauseLocationFollow() {
    if (!_followLocation) return;
    setState(() => _followLocation = false);
  }

  void _moveTo(LatLng point) {
    try {
      _mapController.move(point, 16);
    } catch (_) {}
  }

  bool _sameRoute(List<LatLng> a, List<LatLng> b) {
    if (a.length != b.length || a.length < 2) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index].latitude != b[index].latitude ||
          a[index].longitude != b[index].longitude) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    if (!_mapReadyCompleter.isCompleted) _mapReadyCompleter.complete();
    _sheetController
      ..removeListener(_onSheetMoved)
      ..dispose();
    _viewModel
      ..removeListener(_onViewModel)
      ..dispose();
    super.dispose();
  }

  double get _sheetMinSize => 0.1;

  double get _sheetMaxSize => 0.82;

  double get _sheetInitialSize {
    return switch (_viewModel.stage) {
      RideStage.pickOnMap => 0.28,
      RideStage.route ||
      RideStage.preview => _viewModel.dropoff == null ? 0.24 : 0.34,
      RideStage.estimate => 0.40,
      RideStage.offering => 0.38,
      // The matched/driver-on-the-way content remains scrollable, but should
      // not cover most of the map before the passenger expands it.
      RideStage.matched => 0.44,
      RideStage.payment => 0.44,
      RideStage.success => 0.52,
      _ => 0.34,
    };
  }

  bool get _shouldFollowPassengerLocation {
    // Keep route planning as an overview, but follow the passenger during an
    // active matched ride so the live map stays centered on their movement.
    return _viewModel.stage == RideStage.matched;
  }

  List<double> get _sheetSnapSizes {
    // Keep a stable snap list so DraggableScrollableSheet does not
    // rewrite extent during build when the stage changes.
    return RidonsTripSheetHost.defaultSnapSizes;
  }

  void _maybeResizeSheet() {
    final stage = _viewModel.stage;
    final hasDropoff = _viewModel.dropoff != null;
    if (stage == RideStage.search ||
        _viewModel.locationPromptNeeded ||
        _viewModel.coverageNeedsUserAction ||
        !_viewModel.bootstrapped) {
      return;
    }
    if (_routePresentationRunning || _pendingRoutePresentation != null) return;
    final target = _sheetInitialSize.clamp(_sheetMinSize, _sheetMaxSize);
    if (_sheetStage == stage && _sheetHasDropoff == hasDropoff) {
      return;
    }
    _sheetStage = stage;
    _sheetHasDropoff = hasDropoff;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sheetController.isAttached) return;
      _sheetFraction = target;
      _sheetController.animateTo(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _collapseSheet() {
    if (!_sheetController.isAttached) return;
    if (_sheetController.size <= _sheetMinSize + 0.02) return;
    _sheetController.animateTo(
      _sheetMinSize,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _onSheetMoved() {
    if (!_sheetController.isAttached) return;
    final size = _sheetController.size;
    final collapsed = size <= _sheetMinSize + 0.06;
    if (collapsed == _sheetCollapsed && (size - _sheetFraction).abs() < 0.005) {
      return;
    }
    // Defer — controller can notify while DraggableScrollableSheet updates.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_sheetController.isAttached) return;
      final next = _sheetController.size;
      final nextCollapsed = next <= _sheetMinSize + 0.06;
      if (nextCollapsed == _sheetCollapsed &&
          (next - _sheetFraction).abs() < 0.005) {
        return;
      }
      setState(() {
        _sheetCollapsed = nextCollapsed;
        _sheetFraction = next;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _viewModel,
      builder: (context, _) {
        final searching = _viewModel.stage == RideStage.search;
        final success = _viewModel.stage == RideStage.success;
        final askingLocation = _viewModel.locationPromptNeeded;
        final planningTrip =
            _viewModel.stage == RideStage.route ||
            _viewModel.stage == RideStage.preview ||
            _viewModel.stage == RideStage.estimate;
        final coverageBlocked =
            planningTrip &&
            !askingLocation &&
            _viewModel.coverageNeedsUserAction;
        final showRideSheet =
            _viewModel.bootstrapped &&
            !askingLocation &&
            !coverageBlocked &&
            !searching &&
            !success;
        final showDestinationChip =
            _sheetCollapsed &&
            showRideSheet &&
            _viewModel.dropoffLabel.isNotEmpty;
        final sheetFraction = showRideSheet ? _sheetFraction : 0.0;
        return PopScope<Object?>(
          canPop: !_viewModel.interceptsSystemBack,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            _viewModel.handleSystemBack();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: _PassengerMap(
                  controller: _mapController,
                  viewModel: _viewModel,
                  routeAnimationEnabled: _routeAnimationEnabled,
                  pickerMarkerIcon: _pickerMarkerIcon,
                  passengerMarkerIcon: _passengerMarkerIcon,
                  driverMarkerIcon: _driverMarkerIcon,
                  assignedDriverMarkerIcon: _assignedDriverMarkerIcon,
                  pickupMarkerIcon: _pickupMarkerIcon,
                  dropoffMarkerIcon: _dropoffMarkerIcon,
                  etaMarkerIcons: _etaMarkerIcons,
                  previewedRouteIndex: _previewedRouteIndex,
                  onRoutePreview: (index) {
                    if (_previewedRouteIndex == index) return;
                    setState(() => _previewedRouteIndex = index);
                  },
                  sheetFraction: sheetFraction,
                  followLocation:
                      _followLocation && _shouldFollowPassengerLocation,
                  topTrailingControl: Material(
                    color: context.ridonsSheet,
                    elevation: 4,
                    shape: const CircleBorder(),
                    child: RidonsNotificationBell(
                      unreadCount: ref
                          .watch(notificationCenterProvider)
                          .unreadCount,
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const NotificationInboxView(),
                        ),
                      ),
                    ),
                  ),
                  onRecenter: askingLocation || searching
                      ? null
                      : _recenterOnYou,
                  onMapInteraction: _pauseLocationFollow,
                  deviceHeadingStream: _compassService.headingStream,
                  onMapTap: askingLocation ? null : _collapseSheet,
                  onMapReady: () {
                    _mapReady = true;
                    if (!_mapReadyCompleter.isCompleted) {
                      _mapReadyCompleter.complete();
                    }
                    _centerOnGpsIfNeeded();
                  },
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: RouteHeaderChip(
                  viewModel: _viewModel,
                  visible: showDestinationChip,
                ),
              ),
              Positioned.fill(
                key: const ValueKey('passenger-trip-sheet-layer'),
                child: Offstage(
                  offstage: !showRideSheet,
                  child: RidonsTripSheetHost(
                    controller: _sheetController,
                    initialChildSize: 0.34,
                    minChildSize: _sheetMinSize,
                    maxChildSize: _sheetMaxSize,
                    snapSizes: _sheetSnapSizes,
                    // Keep one sheet mounted while the screen changes stages;
                    // conditional mounting can attach this controller to a new
                    // sheet before the old sheet has detached.
                    child: RideFlowPanel(
                      key: ValueKey(_viewModel.stage),
                      viewModel: _viewModel,
                      decorate: false,
                      onFitRoute: _fitRoute,
                    ),
                  ),
                ),
              ),
              if (searching || success)
                Positioned.fill(
                  child: RideFlowPanel(
                    viewModel: _viewModel,
                    onFitRoute: _fitRoute,
                  ),
                ),
              if (!askingLocation &&
                  (_viewModel.locationFixUnavailable ||
                      _viewModel.locationHintLoading))
                Positioned(
                  top: MediaQuery.paddingOf(context).top + 58,
                  left: 12,
                  right: 76,
                  child: _LocationFixHint(
                    message: _viewModel.locationHintLoading
                        ? 'getting_current_location'.tr()
                        : _viewModel.locationPermissionMissing
                        ? 'location_permission_needed'.tr()
                        : 'location_fix_unavailable'.tr(),
                    loading: _viewModel.locationHintLoading,
                    onTap: _viewModel.retryLocation,
                  ),
                ),
              _AnimatedLocationSheet(
                visible: askingLocation,
                locating: _viewModel.locating,
                onAllow: _viewModel.allowLocation,
                onSkip: _viewModel.skipPermissions,
              ),
              if (coverageBlocked)
                CoverageStatusSheet(
                  messageKey: _viewModel.coverageStatusKey,
                  isChecking: _viewModel.checkingCoverage,
                  isError: _viewModel.coverageError != null,
                  actionLabelKey: _viewModel.checkingCoverage
                      ? 'coverage_checking'
                      : _viewModel.coverageError != null
                      ? 'retry'
                      : _viewModel.coverageNeedsPickupChange
                      ? 'coverage_change_pickup'
                      : 'coverage_change_destination',
                  onAction: () {
                    if (_viewModel.coverageError != null) {
                      _viewModel.retryCoverage();
                      return;
                    }
                    _viewModel.openSearch(
                      _viewModel.coverageNeedsPickupChange
                          ? LocationField.pickup
                          : LocationField.dropoff,
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}

class _LocationFixHint extends StatelessWidget {
  const _LocationFixHint({
    required this.message,
    required this.loading,
    required this.onTap,
  });

  final String message;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: context.ridonsSheet,
      elevation: 4,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: loading ? null : onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.my_location_rounded, size: 18, color: colors.primary),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  message,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.ridonsInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (loading)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.primary,
                  ),
                )
              else
                Icon(
                  Icons.refresh_rounded,
                  size: 18,
                  color: context.ridonsMuted,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimatedLocationSheet extends StatefulWidget {
  const _AnimatedLocationSheet({
    required this.visible,
    required this.locating,
    required this.onAllow,
    required this.onSkip,
  });

  final bool visible;
  final bool locating;
  final VoidCallback onAllow;
  final VoidCallback onSkip;

  @override
  State<_AnimatedLocationSheet> createState() => _AnimatedLocationSheetState();
}

class _AnimatedLocationSheetState extends State<_AnimatedLocationSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _offset;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
      reverseDuration: const Duration(milliseconds: 320),
    );
    _offset = Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
        .animate(
          CurvedAnimation(
            parent: _controller,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        );
    if (widget.visible) {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedLocationSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    if (widget.visible) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        if (_controller.isDismissed && !widget.visible) {
          return const SizedBox.shrink();
        }
        return Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SlideTransition(
            position: _offset,
            child: LocationAccessSheet(
              locating: widget.locating,
              onAllow: widget.onAllow,
              onSkip: widget.onSkip,
            ),
          ),
        );
      },
    );
  }
}

class _PassengerMap extends StatelessWidget {
  const _PassengerMap({
    required this.controller,
    required this.viewModel,
    required this.routeAnimationEnabled,
    required this.pickerMarkerIcon,
    required this.passengerMarkerIcon,
    required this.driverMarkerIcon,
    required this.assignedDriverMarkerIcon,
    required this.pickupMarkerIcon,
    required this.dropoffMarkerIcon,
    required this.etaMarkerIcons,
    required this.previewedRouteIndex,
    required this.onRoutePreview,
    required this.sheetFraction,
    required this.followLocation,
    required this.deviceHeadingStream,
    required this.topTrailingControl,
    this.onRecenter,
    this.onMapTap,
    this.onMapReady,
    this.onMapInteraction,
  });

  final RidonsMapController controller;
  final HomeMapViewModel viewModel;
  final bool routeAnimationEnabled;
  final gmaps.BitmapDescriptor? pickerMarkerIcon;
  final gmaps.BitmapDescriptor? passengerMarkerIcon;
  final gmaps.BitmapDescriptor? driverMarkerIcon;
  final gmaps.BitmapDescriptor? assignedDriverMarkerIcon;
  final gmaps.BitmapDescriptor? pickupMarkerIcon;
  final gmaps.BitmapDescriptor? dropoffMarkerIcon;
  final Map<String, gmaps.BitmapDescriptor> etaMarkerIcons;
  final int previewedRouteIndex;
  final ValueChanged<int> onRoutePreview;
  final double sheetFraction;
  final bool followLocation;
  final Stream<double> deviceHeadingStream;
  final Widget topTrailingControl;
  final VoidCallback? onRecenter;
  final VoidCallback? onMapTap;
  final VoidCallback? onMapReady;
  final VoidCallback? onMapInteraction;

  @override
  Widget build(BuildContext context) {
    final pickup = viewModel.pickup;
    final dropoff = viewModel.dropoff;
    final isPlanningRoute =
        viewModel.stage == RideStage.route ||
        viewModel.stage == RideStage.preview ||
        viewModel.stage == RideStage.estimate;
    final candidate = viewModel.pickCandidate;
    final you = viewModel.userPoint;
    final showPickupPin =
        pickup != null &&
        !(viewModel.stage == RideStage.pickOnMap &&
            viewModel.activeField == LocationField.pickup) &&
        !viewModel.pickupIsUser &&
        (you == null ||
            pickup.latitude != you.latitude ||
            pickup.longitude != you.longitude);
    final showDrivers = viewModel.nearbyDrivers.isNotEmpty;
    final routeHasPoints =
        viewModel.routePoints.length >= 2 &&
        viewModel.stage != RideStage.pickOnMap;
    final destinationCoord = routeHasPoints
        ? viewModel.routePoints.last
        : (dropoff != null
              ? LatLng(dropoff.latitude, dropoff.longitude)
              : null);
    final pickupCoord = routeHasPoints
        ? viewModel.routePoints.first
        : (pickup != null ? LatLng(pickup.latitude, pickup.longitude) : null);
    final showDriverTrack =
        viewModel.stage == RideStage.matched &&
        !viewModel.isInProgress &&
        viewModel.driverTrackPoints.length >= 2;
    final routePaths = [
      viewModel.routePoints,
      ...viewModel.routeAlternatives.map((route) => route.points),
    ];
    final activeRouteIndex = previewedRouteIndex.clamp(
      0,
      routePaths.length - 1,
    ).toInt();
    final activeEtaPosition = routeHasPoints
        ? RoutingService.distinctRouteLabelPoint(
            routePaths,
            activeRouteIndex,
          )
        : null;
    final isRoutePreviewStage =
        viewModel.stage == RideStage.route ||
        viewModel.stage == RideStage.preview ||
        viewModel.stage == RideStage.estimate;

    return RidonsMapView(
      controller: controller,
      center: viewModel.mapCenter,
      initialZoom: 15.4,
      followLocation: followLocation,
      // Keep pickup and route planning flat/north-up. Enable camera orientation
      // controls only once a driver has matched this passenger.
      allowHeadingFollow: viewModel.stage == RideStage.matched,
      allowTilt: viewModel.stage == RideStage.matched,
      routeAnimationEnabled: routeAnimationEnabled || !isPlanningRoute,
      followPoint: you,
      bottomControlsOffset: _mapControlBottom(context, sheetFraction),
      topTrailingControl: topTrailingControl,
      onRecenter: onRecenter,
      deviceHeadingStream: deviceHeadingStream,
      onMapReady: onMapReady,
      onMapInteraction: () {
        onMapInteraction?.call();
      },
      onCameraIdle: viewModel.updateMapViewportCenter,
      onTap: (point) {
        if (viewModel.stage == RideStage.pickOnMap) {
          // Tapping the map drops the native draggable pin at that coordinate.
          unawaited(viewModel.pickOnMap(point));
          return;
        }
        onMapTap?.call();
      },
      circles: {
        if (you != null && viewModel.hasGpsFix)
          gmaps.Circle(
            circleId: const gmaps.CircleId('gps-accuracy'),
            center: toGoogleLatLng(you),
            radius: viewModel.gpsAccuracyMeters,
            fillColor: const Color(0x184285F4),
            strokeColor: const Color(0x554285F4),
            strokeWidth: 1,
          ),
      },
      polylines: {
        if (viewModel.routePoints.length >= 2 &&
            viewModel.stage != RideStage.pickOnMap) ...[
          for (
            var index = 0;
            index < viewModel.routeAlternatives.length;
            index++
          )
            if (viewModel.routeAlternatives[index].points.length >= 2)
              gmaps.Polyline(
                polylineId: gmaps.PolylineId('alternative-route-$index'),
                points: viewModel.routeAlternatives[index].points
                    .map(toGoogleLatLng)
                    .toList(),
                color: RidonsColors.primary.withValues(alpha: 0.35),
                width: 4,
                consumeTapEvents: isRoutePreviewStage,
                onTap: isRoutePreviewStage
                    ? () => onRoutePreview(index + 1)
                    : null,
              ),
          gmaps.Polyline(
            polylineId: const gmaps.PolylineId('passenger-route'),
            points: viewModel.routePoints.map(toGoogleLatLng).toList(),
            color: showDriverTrack
                ? (Theme.of(context).brightness == Brightness.dark
                      ? const Color(0x88FFFFFF)
                      : const Color(0x66515A6B))
                : RidonsColors.primary,
            width: 5,
            consumeTapEvents: isRoutePreviewStage,
            onTap: isRoutePreviewStage ? () => onRoutePreview(0) : null,
          ),
          if (showDriverTrack)
            gmaps.Polyline(
              polylineId: const gmaps.PolylineId('driver-track'),
              points: viewModel.driverTrackPoints.map(toGoogleLatLng).toList(),
              color: RidonsColors.primary,
              width: 5,
            ),
        ],
      },
      markers: {
        if (routeHasPoints && viewModel.stage != RideStage.pickOnMap) ...[
          if (etaMarkerIcons['route-eta-$activeRouteIndex'] != null &&
              activeEtaPosition != null)
            gmaps.Marker(
              markerId: const gmaps.MarkerId('route-eta-active'),
              position: toGoogleLatLng(activeEtaPosition),
              icon: etaMarkerIcons['route-eta-$activeRouteIndex']!,
              // The bubble tail is the geographic anchor, so the route line
              // meets its tip while the label itself floats clear of the road.
              anchor: const Offset(0.18, 1),
              zIndexInt: 20,
              flat: false,
              consumeTapEvents: true,
              onTap: () => onRoutePreview(activeRouteIndex),
            ),
        ],
        if (you != null &&
            viewModel.stage != RideStage.pickOnMap &&
            passengerMarkerIcon != null)
          gmaps.Marker(
            markerId: const gmaps.MarkerId('passenger-location'),
            position: toGoogleLatLng(you),
            icon: passengerMarkerIcon!,
            // The passenger glyph is a centered dot, not a pin with a bottom tip.
            anchor: const Offset(0.5, 0.5),
            consumeTapEvents: true,
            onTap: () => showMapMarkerInfoSheet(
              context,
              title: 'your_location',
              details: {
                'status': 'active'.tr(),
                'coordinates':
                    '${you.latitude.toStringAsFixed(5)}, ${you.longitude.toStringAsFixed(5)}',
              },
            ),
          ),
        if (showDrivers && driverMarkerIcon != null)
          for (final driver in viewModel.nearbyDrivers)
            gmaps.Marker(
              markerId: gmaps.MarkerId('nearby-driver-${driver.id}'),
              position: toGoogleLatLng(driver.point),
              anchor: const Offset(0.5, 0.5),
              icon: driver.id == viewModel.focusedDriverId
                  ? (assignedDriverMarkerIcon ?? driverMarkerIcon!)
                  : driverMarkerIcon!,
              consumeTapEvents: true,
              onTap: () => showMapMarkerInfoSheet(
                context,
                title: 'driver',
                subtitle: driver.id,
                details: {
                  'status': 'online'.tr(),
                  'speed': '${driver.speedKmh.toStringAsFixed(1)} km/h',
                  'heading': '${driver.headingDeg.toStringAsFixed(0)}°',
                },
              ),
            ),
        if (showPickupPin && pickupCoord != null && pickupMarkerIcon != null)
          gmaps.Marker(
            markerId: const gmaps.MarkerId('pickup-location'),
            position: toGoogleLatLng(pickupCoord),
            icon: pickupMarkerIcon!,
          ),
        if (dropoff != null &&
            destinationCoord != null &&
            dropoffMarkerIcon != null &&
            !(viewModel.stage == RideStage.pickOnMap &&
                viewModel.activeField == LocationField.dropoff))
          gmaps.Marker(
            markerId: const gmaps.MarkerId('dropoff-location'),
            position: toGoogleLatLng(destinationCoord),
            icon: dropoffMarkerIcon!,
          ),
        if (candidate != null &&
            viewModel.stage != RideStage.pickOnMap &&
            dropoffMarkerIcon != null)
          gmaps.Marker(
            markerId: const gmaps.MarkerId('pickup-candidate'),
            position: gmaps.LatLng(candidate.latitude, candidate.longitude),
            icon: dropoffMarkerIcon!,
          ),
        if (viewModel.stage == RideStage.pickOnMap && pickerMarkerIcon != null)
          gmaps.Marker(
            // Reuse the endpoint marker identity while replacing its position,
            // rather than adding a separate picker marker beside the old pin.
            markerId: gmaps.MarkerId(
              viewModel.activeField == LocationField.pickup
                  ? 'pickup-location'
                  : 'dropoff-location',
            ),
            position: candidate == null
                ? toGoogleLatLng(viewModel.mapCenter)
                : gmaps.LatLng(candidate.latitude, candidate.longitude),
            icon: pickerMarkerIcon!,
            draggable: true,
            zIndexInt: 100,
            anchor: const Offset(0.5, 0.98),
            onDragEnd: (point) => unawaited(
              viewModel.pickOnMap(LatLng(point.latitude, point.longitude)),
            ),
          ),
      },
    );
  }
}

double _mapControlBottom(BuildContext context, double sheetFraction) {
  final media = MediaQuery.of(context);
  final height = media.size.height;
  final topSafe = media.padding.top + 80;
  final raw = height * sheetFraction + 12;
  return raw.clamp(16.0, (height - topSafe - 56).clamp(16.0, height));
}

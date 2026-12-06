import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart';

import '../theme/ridons_colors.dart';

/// Camera adapter shared by the passenger and driver map screens.
class RidonsMapController {
  gmaps.GoogleMapController? _controller;
  double _zoom = 15;
  double _bearing = 0;
  double _tilt = 0;
  LatLng? _target;
  bool _programmaticCameraMove = false;
  Completer<void>? _cameraIdleCompleter;

  double get zoom => _zoom;
  double get bearing => _bearing;
  double get tilt => _tilt;
  bool get isProgrammaticCameraMove => _programmaticCameraMove;

  void attach(gmaps.GoogleMapController controller) => _controller = controller;

  void updateCamera(gmaps.CameraPosition camera) {
    _zoom = camera.zoom;
    _bearing = camera.bearing;
    _tilt = camera.tilt;
    _target = LatLng(camera.target.latitude, camera.target.longitude);
  }

  Future<void> move(LatLng point, double zoom) async {
    _zoom = zoom;
    _programmaticCameraMove = true;
    try {
      await _controller?.animateCamera(
        gmaps.CameraUpdate.newCameraPosition(
          gmaps.CameraPosition(
            target: toGoogleLatLng(point),
            zoom: zoom,
            bearing: _bearing,
            tilt: _tilt,
          ),
        ),
      );
    } finally {
      _programmaticCameraMove = false;
    }
  }

  Future<void> fitPoints(List<LatLng> points, EdgeInsets padding) async {
    if (points.length < 2 || _controller == null) return;
    var south = points.first.latitude;
    var north = south;
    var west = points.first.longitude;
    var east = west;
    for (final point in points.skip(1)) {
      south = math.min(south, point.latitude);
      north = math.max(north, point.latitude);
      west = math.min(west, point.longitude);
      east = math.max(east, point.longitude);
    }
    if (south == north && west == east) {
      await move(points.first, 16);
      return;
    }
    _programmaticCameraMove = true;
    final cameraIdle = Completer<void>();
    _cameraIdleCompleter = cameraIdle;
    try {
      await _controller!.animateCamera(
        gmaps.CameraUpdate.newLatLngBounds(
          gmaps.LatLngBounds(
            southwest: gmaps.LatLng(south, west),
            northeast: gmaps.LatLng(north, east),
          ),
          math.max(
            padding.left,
            math.max(padding.top, math.max(padding.right, padding.bottom)),
          ),
        ),
      );
      await cameraIdle.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () {},
      );
    } finally {
      if (identical(_cameraIdleCompleter, cameraIdle)) {
        _cameraIdleCompleter = null;
      }
      _programmaticCameraMove = false;
    }
  }

  void _notifyCameraIdle() {
    final completer = _cameraIdleCompleter;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  Future<void> rotateNorth({bool flatten = false}) => setOrientation(
    bearing: 0,
    tilt: flatten ? 0 : null,
  );

  Future<void> setOrientation({double? bearing, double? tilt}) async {
    final map = _controller;
    final target = _target;
    if (target == null) return;
    _bearing = (bearing ?? _bearing) % 360;
    if (_bearing < 0) _bearing += 360;
    _tilt = (tilt ?? _tilt).clamp(0.0, 60.0).toDouble();
    if (map == null) return;
    _programmaticCameraMove = true;
    try {
      await map.animateCamera(
        gmaps.CameraUpdate.newCameraPosition(
          gmaps.CameraPosition(
            target: toGoogleLatLng(target),
            zoom: _zoom,
            bearing: _bearing,
            tilt: _tilt,
          ),
        ),
      );
    } finally {
      _programmaticCameraMove = false;
    }
  }
}

gmaps.LatLng toGoogleLatLng(LatLng point) =>
    gmaps.LatLng(point.latitude, point.longitude);

Set<gmaps.LatLng> toGooglePoints(Iterable<LatLng> points) =>
    points.map(toGoogleLatLng).toSet();

/// Shared Google Maps surface used by passenger, driver, and trip-history maps.
class RidonsMapView extends StatefulWidget {
  const RidonsMapView({
    super.key,
    required this.controller,
    required this.center,
    this.markers = const {},
    this.polylines = const {},
    this.circles = const {},
    this.initialZoom = 15,
    this.bottomControlsOffset = 0,
    this.topTrailingControl,
    this.onRecenter,
    this.onTap,
    this.onMapReady,
    this.deviceHeadingStream,
    this.allowHeadingFollow = false,
    this.allowTilt = false,
    this.followLocation = false,
    this.routeAnimationEnabled = true,
    this.followPoint,
    this.onMapInteraction,
    this.onCameraIdle,
  });

  final RidonsMapController controller;
  final LatLng center;
  final double initialZoom;
  final double bottomControlsOffset;
  final Widget? topTrailingControl;
  final VoidCallback? onRecenter;
  final Set<gmaps.Marker> markers;
  final Set<gmaps.Polyline> polylines;
  final Set<gmaps.Circle> circles;
  final ValueChanged<LatLng>? onTap;
  final VoidCallback? onMapReady;
  final Stream<double>? deviceHeadingStream;
  final bool allowHeadingFollow;
  final bool allowTilt;
  final bool followLocation;
  final bool routeAnimationEnabled;
  final LatLng? followPoint;
  final VoidCallback? onMapInteraction;
  final ValueChanged<LatLng>? onCameraIdle;

  @override
  State<RidonsMapView> createState() => _RidonsMapViewState();
}

class _RidonsMapViewState extends State<RidonsMapView> {
  late bool _following = widget.followLocation;
  var _mapReady = false;
  double _bearing = 0;
  Timer? _routeDrawTimer;
  Timer? _headingCameraTimer;
  StreamSubscription<double>? _headingEvents;
  double? _deviceHeading;
  double? _lastAppliedHeading;
  var _headingFollowEnabled = false;
  var _tiltEnabled = false;
  Set<gmaps.PolylineId> _animatingRouteIds = const {};
  Map<gmaps.PolylineId, _RouteMeasure> _routeMeasures = const {};
  double _routeDrawProgress = 1;
  bool _disableAnimations = false;
  DateTime? _routeDrawStartedAt;

  static const _routeDrawDuration = Duration(milliseconds: 2500);
  // Native map polyline updates cross the platform channel, so cap redraws
  // instead of sending a new full geometry on every ~30 FPS timer tick.
  static const _routeDrawFrame = Duration(milliseconds: 70);

  @override
  void initState() {
    super.initState();
    widget.controller._zoom = widget.initialZoom;
    widget.controller._target = widget.center;
    _listenForHeading(
      widget.allowHeadingFollow ? widget.deviceHeadingStream : null,
    );
    if (widget.routeAnimationEnabled) {
      _prepareRouteDraw(widget.polylines, startAfterFrame: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (_disableAnimations && _animatingRouteIds.isNotEmpty) {
      _routeDrawTimer?.cancel();
      _routeDrawTimer = null;
      _animatingRouteIds = const {};
      _routeMeasures = const {};
      _routeDrawProgress = 1;
    }
  }

  @override
  void didUpdateWidget(covariant RidonsMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deviceHeadingStream != widget.deviceHeadingStream ||
        oldWidget.allowHeadingFollow != widget.allowHeadingFollow) {
      _listenForHeading(
        widget.allowHeadingFollow ? widget.deviceHeadingStream : null,
      );
    }
    final resetHeading =
        _headingFollowEnabled && !widget.allowHeadingFollow;
    final resetTilt = _tiltEnabled && !widget.allowTilt;
    if (resetHeading || resetTilt) {
      if (resetHeading) {
        _headingFollowEnabled = false;
        _headingCameraTimer?.cancel();
        _headingCameraTimer = null;
        _lastAppliedHeading = null;
      }
      if (resetTilt) _tiltEnabled = false;
      unawaited(
        widget.controller.setOrientation(
          bearing: resetHeading ? 0 : null,
          tilt: resetTilt ? 0 : null,
        ),
      );
    }
    if (!widget.routeAnimationEnabled) {
      _routeDrawTimer?.cancel();
      _routeDrawTimer = null;
      _animatingRouteIds = const {};
      _routeMeasures = const {};
      _routeDrawProgress = 1;
    } else if (!oldWidget.routeAnimationEnabled ||
        !_sameRouteGeometry(oldWidget.polylines, widget.polylines)) {
      _prepareRouteDraw(widget.polylines);
    }
    if (!widget.followLocation) {
      _following = false;
      return;
    }
    if (!oldWidget.followLocation && widget.followLocation) _following = true;
    if (_following && !_samePoint(oldWidget.followPoint, widget.followPoint)) {
      _scheduleFollow(widget.followPoint);
    }
  }

  @override
  void dispose() {
    _routeDrawTimer?.cancel();
    _headingCameraTimer?.cancel();
    _headingEvents?.cancel();
    super.dispose();
  }

  void _listenForHeading(Stream<double>? stream) {
    _headingEvents?.cancel();
    _headingEvents = stream?.listen((heading) {
      if (!heading.isFinite) return;
      _deviceHeading = heading % 360;
      if (_deviceHeading! < 0) _deviceHeading = _deviceHeading! + 360;
      if (_headingFollowEnabled) _scheduleHeadingCameraUpdate();
    });
  }

  void _scheduleHeadingCameraUpdate() {
    if (_headingCameraTimer?.isActive ?? false) return;
    _headingCameraTimer = Timer(const Duration(milliseconds: 120), () {
      _headingCameraTimer = null;
      if (!mounted || !_headingFollowEnabled) return;
      final heading = _deviceHeading;
      if (heading == null) return;
      final previous = _lastAppliedHeading ?? widget.controller.bearing;
      var difference = (heading - previous).abs();
      if (difference > 180) difference = 360 - difference;
      if (difference < 1.5) return;
      _lastAppliedHeading = heading;
      unawaited(
        widget.controller.setOrientation(
          bearing: heading,
          tilt: _tiltEnabled ? 45 : 0,
        ),
      );
    });
  }

  void _toggleHeadingFollow() {
    if (!widget.allowHeadingFollow) {
      unawaited(widget.controller.rotateNorth());
      return;
    }
    final enabled = !_headingFollowEnabled;
    setState(() => _headingFollowEnabled = enabled);
    if (enabled) {
      _lastAppliedHeading = null;
      _scheduleHeadingCameraUpdate();
    } else {
      _headingCameraTimer?.cancel();
      _headingCameraTimer = null;
      _lastAppliedHeading = null;
      unawaited(widget.controller.rotateNorth());
    }
  }

  void _toggleTilt() {
    final enabled = !_tiltEnabled;
    setState(() {
      _tiltEnabled = enabled;
      // 3D navigation should orient with the handset. Keep heading-follow
      // independent when users later switch back to a flat map.
      if (enabled && widget.allowHeadingFollow) {
        _headingFollowEnabled = true;
        _lastAppliedHeading = null;
      }
    });
    unawaited(widget.controller.setOrientation(tilt: enabled ? 45 : 0));
    if (enabled && widget.allowHeadingFollow) {
      _scheduleHeadingCameraUpdate();
    }
  }

  bool _isRoutePolyline(gmaps.Polyline polyline) =>
      polyline.polylineId.value.toLowerCase().contains('route');

  bool _shouldAnimateRoute(gmaps.Polyline polyline) =>
      _isRoutePolyline(polyline) &&
      !polyline.polylineId.value.toLowerCase().startsWith('alternative-route-');

  bool _sameRouteGeometry(
    Set<gmaps.Polyline> before,
    Set<gmaps.Polyline> after,
  ) {
    final oldRoutes = {
      for (final line in before.where(_isRoutePolyline))
        line.polylineId.value: line.points,
    };
    final newRoutes = {
      for (final line in after.where(_isRoutePolyline))
        line.polylineId.value: line.points,
    };
    if (oldRoutes.length != newRoutes.length) return false;
    for (final entry in oldRoutes.entries) {
      final next = newRoutes[entry.key];
      final previous = entry.value;
      if (next == null || next.length != previous.length) return false;
      for (var index = 0; index < previous.length; index++) {
        if (previous[index].latitude != next[index].latitude ||
            previous[index].longitude != next[index].longitude) {
          return false;
        }
      }
    }
    return true;
  }

  void _prepareRouteDraw(
    Set<gmaps.Polyline> polylines, {
    bool startAfterFrame = false,
  }) {
    _routeDrawTimer?.cancel();
    final routes = polylines.where(_shouldAnimateRoute).toList();
    final routeIds = routes.map((line) => line.polylineId).toSet();
    if (routeIds.isEmpty || _disableAnimations) {
      _routeDrawTimer = null;
      _animatingRouteIds = const {};
      _routeMeasures = const {};
      _routeDrawProgress = 1;
      return;
    }

    _animatingRouteIds = routeIds;
    _routeMeasures = {
      for (final route in routes)
        route.polylineId: _RouteMeasure.fromPoints(route.points),
    };
    _routeDrawProgress = 0;
    void start() {
      if (!mounted || _disableAnimations || _animatingRouteIds.isEmpty) return;
      _routeDrawStartedAt = DateTime.now();
      _routeDrawTimer = Timer.periodic(_routeDrawFrame, (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        final elapsed = DateTime.now().difference(_routeDrawStartedAt!);
        final rawProgress =
            elapsed.inMicroseconds / _routeDrawDuration.inMicroseconds;
        // Linear progress keeps the route head moving at a steady visual speed.
        final progress = rawProgress.clamp(0.0, 1.0);
        if (rawProgress >= 1) {
          timer.cancel();
          _routeDrawTimer = null;
          setState(() {
            _routeDrawProgress = 1;
            _animatingRouteIds = const {};
          });
        } else {
          setState(() => _routeDrawProgress = progress);
        }
      });
    }

    if (startAfterFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) => start());
    } else {
      start();
    }
  }

  Set<gmaps.Polyline> _visiblePolylines() => {
    for (final line in widget.polylines)
      if (widget.routeAnimationEnabled || !_isRoutePolyline(line))
        if (!_animatingRouteIds.contains(line.polylineId) ||
            _routeDrawProgress >= 1)
          line
        else
          line.copyWith(
            pointsParam: _pointsThrough(line, _routeDrawProgress),
          ),
  };

  List<gmaps.LatLng> _pointsThrough(
    gmaps.Polyline line,
    double progress,
  ) {
    final points = line.points;
    if (points.length < 2 || progress >= 1) return points;
    final measure = _routeMeasures[line.polylineId];
    if (measure == null || measure.totalLength <= 0) return points;

    final targetLength = measure.totalLength * progress.clamp(0.0, 1.0);
    final endIndex = measure.firstVertexAtOrAfter(targetLength);
    final segmentStartLength = measure.cumulativeLengths[endIndex - 1];
    final segmentEndLength = measure.cumulativeLengths[endIndex];
    final segmentLength = segmentEndLength - segmentStartLength;
    if (segmentLength <= 0) return points.sublist(0, endIndex + 1);

    final fraction =
        ((targetLength - segmentStartLength) / segmentLength).clamp(0.0, 1.0);
    final start = points[endIndex - 1];
    final end = points[endIndex];
    final visible = points.sublist(0, endIndex)
      ..add(
        gmaps.LatLng(
          start.latitude + (end.latitude - start.latitude) * fraction,
          start.longitude + (end.longitude - start.longitude) * fraction,
        ),
      );
    return visible;
  }

  bool _samePoint(LatLng? a, LatLng? b) => a == null || b == null
      ? a == b
      : a.latitude == b.latitude && a.longitude == b.longitude;

  void _scheduleFollow(LatLng? point) {
    if (point == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_mapReady || !_following) return;
      widget.controller.move(point, widget.controller.zoom);
    });
  }

  void _onMapCreated(gmaps.GoogleMapController controller) {
    widget.controller.attach(controller);
    _mapReady = true;
    _scheduleFollow(widget.followPoint);
    widget.onMapReady?.call();
  }

  void _recenter() {
    _following = true;
    widget.onRecenter?.call();
    _scheduleFollow(widget.followPoint);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final controlAnimationDuration = media.disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 240);
    final controls = <Widget>[];
    final controlIds = <String>[];
    if (widget.topTrailingControl != null) {
      controls.add(widget.topTrailingControl!);
      controlIds.add('notifications');
    }
    controls.add(
      _MapControlButton(
        tooltip: widget.allowHeadingFollow && !_headingFollowEnabled
            ? 'follow_device_direction'.tr()
            : 'reset_map_north'.tr(),
        onPressed: _toggleHeadingFollow,
        icon: _NorthCompass(
          mapBearing: _bearing,
        ),
      ),
    );
    controlIds.add('compass');
    if (widget.allowTilt) {
      controls.add(
        _MapControlButton(
          tooltip: _tiltEnabled ? 'switch_to_2d'.tr() : 'switch_to_3d'.tr(),
          onPressed: _toggleTilt,
          selected: _tiltEnabled,
          selectedColor: RidonsColors.primary,
          animationDuration: controlAnimationDuration,
          icon: Icon(
            Icons.explore_rounded,
            color: _tiltEnabled
                ? Colors.white
                : Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
      controlIds.add('tilt');
    }
    if (widget.onRecenter != null) {
      controls.add(
        _MapControlButton(
          tooltip: 'my_location'.tr(),
          onPressed: _recenter,
          icon: Icon(Icons.my_location_rounded, color: RidonsColors.primary),
        ),
      );
      controlIds.add('recenter');
    }
    final controlsExtent = controls.length * 56.0 - 8.0;
    final visibleMapHeight = media.size.height - widget.bottomControlsOffset;
    final useRowControls =
        visibleMapHeight - controlsExtent < media.padding.top + 8;
    final controlLayout = AnimatedContainer(
      duration: controlAnimationDuration,
      curve: Curves.easeInOutCubic,
      width: useRowControls ? controlsExtent : 48,
      height: useRowControls ? 48 : controlsExtent,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          for (var index = 0; index < controls.length; index++)
            AnimatedPositioned(
              key: ValueKey(controlIds[index]),
              duration: controlAnimationDuration,
              curve: Curves.easeInOutCubic,
              width: 48,
              height: 48,
              top: useRowControls ? 0 : index * 56.0,
              right: useRowControls ? (controls.length - index - 1) * 56.0 : 0,
              child: controls[index],
            ),
        ],
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        gmaps.GoogleMap(
          initialCameraPosition: gmaps.CameraPosition(
            target: toGoogleLatLng(widget.center),
            zoom: widget.initialZoom,
          ),
          markers: widget.markers,
          polylines: _visiblePolylines(),
          circles: widget.circles,
          minMaxZoomPreference: const gmaps.MinMaxZoomPreference(3, 19),
          compassEnabled: false,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          trafficEnabled: false,
          style: _mapStyle(context),
          onMapCreated: _onMapCreated,
          onTap: widget.onTap == null
              ? null
              : (point) =>
                    widget.onTap!(LatLng(point.latitude, point.longitude)),
          onCameraMoveStarted: () {
            if (_following && !widget.controller.isProgrammaticCameraMove) {
              _following = false;
              widget.onMapInteraction?.call();
            }
            if (_headingFollowEnabled &&
                !widget.controller.isProgrammaticCameraMove) {
              _headingCameraTimer?.cancel();
              _headingCameraTimer = null;
              setState(() => _headingFollowEnabled = false);
            }
          },
          onCameraMove: (camera) {
            widget.controller.updateCamera(camera);
            if ((camera.bearing - _bearing).abs() > 0.1) {
              setState(() => _bearing = camera.bearing);
            }
          },
          onCameraIdle: () {
            widget.controller._notifyCameraIdle();
            final target = widget.controller._target;
            if (target != null) widget.onCameraIdle?.call(target);
          },
        ),
        Positioned(
          right: 12,
          bottom: widget.bottomControlsOffset,
          child: controlLayout,
        ),
      ],
    );
  }

  String? _mapStyle(BuildContext context) {
    if (Theme.of(context).brightness != Brightness.dark) return null;
    return '''[
      {"elementType":"geometry","stylers":[{"color":"#242a30"}]},
      {"elementType":"labels.text.fill","stylers":[{"color":"#aeb8c2"}]},
      {"elementType":"labels.text.stroke","stylers":[{"color":"#242a30"}]},
      {"featureType":"road","elementType":"geometry","stylers":[{"color":"#39434c"}]},
      {"featureType":"road.arterial","elementType":"geometry","stylers":[{"color":"#46515b"}]},
      {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#535e67"}]},
      {"featureType":"water","elementType":"geometry","stylers":[{"color":"#17252e"}]},
      {"featureType":"poi","elementType":"labels.text.fill","stylers":[{"color":"#87949e"}]}
    ]''';
  }
}

class _MapControlButton extends StatelessWidget {
  const _MapControlButton({
    required this.tooltip,
    required this.onPressed,
    required this.icon,
    this.selected = false,
    this.selectedColor,
    this.animationDuration = const Duration(milliseconds: 180),
  });
  final String tooltip;
  final VoidCallback onPressed;
  final Widget icon;
  final bool selected;
  final Color? selectedColor;
  final Duration animationDuration;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: animationDuration,
    curve: Curves.easeOutCubic,
    width: 48,
    height: 48,
    decoration: BoxDecoration(
      color: selected
          ? selectedColor ?? RidonsColors.primary
          : Theme.of(context).colorScheme.surface,
      shape: BoxShape.circle,
      boxShadow: const [
        BoxShadow(
          color: Color(0x26000000),
          blurRadius: 8,
          offset: Offset(0, 3),
        ),
      ],
    ),
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: icon,
      style: IconButton.styleFrom(
        fixedSize: const Size(48, 48),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
    ),
  );
}

class _NorthCompass extends StatelessWidget {
  const _NorthCompass({required this.mapBearing});
  final double mapBearing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Transform.rotate(
      angle: -mapBearing * math.pi / 180,
      child: CustomPaint(
        size: const Size.square(24),
        painter: _CompassPainter(
          northColor: colors.primary,
          southColor: colors.onSurfaceVariant,
          ringColor: colors.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _RouteMeasure {
  const _RouteMeasure({
    required this.cumulativeLengths,
    required this.totalLength,
  });

  factory _RouteMeasure.fromPoints(List<gmaps.LatLng> points) {
    final cumulativeLengths = <double>[0];
    for (var index = 0; index < points.length - 1; index++) {
      final start = points[index];
      final end = points[index + 1];
      final meanLatitude =
          (start.latitude + end.latitude) * 0.5 * math.pi / 180;
      final northSouth = end.latitude - start.latitude;
      final eastWest =
          (end.longitude - start.longitude) * math.cos(meanLatitude);
      final segmentLength =
          math.sqrt(northSouth * northSouth + eastWest * eastWest);
      cumulativeLengths.add(cumulativeLengths.last + segmentLength);
    }
    return _RouteMeasure(
      cumulativeLengths: cumulativeLengths,
      totalLength: cumulativeLengths.last,
    );
  }

  final List<double> cumulativeLengths;
  final double totalLength;

  int firstVertexAtOrAfter(double targetLength) {
    var low = 1;
    var high = cumulativeLengths.length - 1;
    while (low < high) {
      final middle = low + (high - low) ~/ 2;
      if (cumulativeLengths[middle] < targetLength) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}

class _CompassPainter extends CustomPainter {
  const _CompassPainter({
    required this.northColor,
    required this.southColor,
    required this.ringColor,
  });
  final Color northColor;
  final Color southColor;
  final Color ringColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * 0.38;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = ringColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
    final north = ui.Path()
      ..moveTo(center.dx, center.dy - radius - 1)
      ..lineTo(center.dx - 3.2, center.dy + 1)
      ..lineTo(center.dx, center.dy)
      ..lineTo(center.dx + 3.2, center.dy + 1)
      ..close();
    final south = ui.Path()
      ..moveTo(center.dx, center.dy + radius + 1)
      ..lineTo(center.dx - 3.2, center.dy - 1)
      ..lineTo(center.dx, center.dy)
      ..lineTo(center.dx + 3.2, center.dy - 1)
      ..close();
    canvas
      ..drawPath(north, Paint()..color = northColor)
      ..drawPath(south, Paint()..color = southColor)
      ..drawCircle(center, 1.5, Paint()..color = ringColor);
  }

  @override
  bool shouldRepaint(_CompassPainter old) =>
      northColor != old.northColor ||
      southColor != old.southColor ||
      ringColor != old.ringColor;
}

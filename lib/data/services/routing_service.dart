import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../domain/models/geo_place.dart';
import '../../domain/models/fare_estimate.dart';
import '../../domain/models/fare_policy.dart';
import '../config/api_config.dart';

/// Traffic-aware road routes from the Ridons backend (Google Routes API).
///
/// Requests encoded road geometry and alternatives through the Ridons gateway.
/// Stale in-flight requests are cancelled when a new route is needed. Google
/// route content is intentionally not cached.
class RoutingService {
  RoutingService({Dio? dio, String? apiBaseUrl})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              // Public demo often takes 4–8s from emulators; don't cut early.
              baseUrl: (apiBaseUrl ?? defaultGatewayUrl()).replaceAll(
                RegExp(r'/+$'),
                '',
              ),
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 8),
              headers: {'Accept': 'application/json'},
            ),
          );

  final Dio _dio;
  static const _distance = Distance();

  CancelToken? _inflight;

  /// Cancels any in-flight [route] call (e.g. user changed dropoff).
  void cancelInFlight() {
    _inflight?.cancel('stale');
    _inflight = null;
  }

  Future<RouteResult> route(
    GeoPlace from,
    GeoPlace to, {
    bool alternatives = true,
    CancelToken? cancelToken,
  }) async {
    cancelInFlight();
    final token = cancelToken ?? CancelToken();
    _inflight = token;

    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/routes/compute',
        data: _routeRequest(from, to, alternatives: alternatives),
        cancelToken: token,
      );
      return _parseRoutes(response.data?['routes']);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        rethrow;
      }
      debugPrint('Google Routes request failed: ${e.type} ${e.message}');
      rethrow;
    } catch (e) {
      debugPrint('Google Routes response error: $e');
      rethrow;
    } finally {
      if (identical(_inflight, token)) {
        _inflight = null;
      }
    }
  }

  /// Fetches route alternatives and the authoritative Ridons fare together.
  /// This runs while the passenger previews the route so the estimate sheet
  /// can reuse the result without another mobile-to-server round trip.
  Future<RouteQuote> quote(
    GeoPlace from,
    GeoPlace to, {
    String vehicleType = 'boda',
  }) async {
    cancelInFlight();
    final token = CancelToken();
    _inflight = token;
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/rides/quote',
        data: {
          ..._routeRequest(from, to, alternatives: true),
          'vehicleType': vehicleType,
        },
        cancelToken: token,
      );
      final data = response.data ?? const <String, dynamic>{};
      final route = _parseRoutes(data['routes']);
      final fareData = data['fare'];
      if (fareData is! Map) {
        throw const FormatException('Fare quote missing from route response');
      }
      return RouteQuote(
        route: route,
        fare: FareEstimate.fromJson(Map<String, dynamic>.from(fareData)),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      debugPrint('Google route and fare quote failed: ${e.type} ${e.message}');
      rethrow;
    } finally {
      if (identical(_inflight, token)) _inflight = null;
    }
  }

  Map<String, Object> _routeRequest(
    GeoPlace from,
    GeoPlace to, {
    required bool alternatives,
  }) => {
    'from': [from.latitude, from.longitude],
    'to': [to.latitude, to.longitude],
    'alternatives': alternatives,
  };

  RouteResult _parseRoutes(Object? rows) {
    if (rows is! List || rows.isEmpty) {
      throw const FormatException('Google Routes returned no route');
    }
    final parsed = <RouteResult>[];
    for (final raw in rows) {
      if (raw is! Map) continue;
      final route = _parseRoute(Map<String, dynamic>.from(raw));
      if (route != null) parsed.add(route);
    }
    if (parsed.isEmpty) {
      throw const FormatException('Google Routes returned invalid geometry');
    }
    parsed.sort((a, b) {
      final byTime = a.durationMin.compareTo(b.durationMin);
      return byTime != 0 ? byTime : a.distanceKm.compareTo(b.distanceKm);
    });
    return parsed.first.copyWith(
      method: 'google_routes_two_wheeler',
      alternatives: parsed.skip(1).toList(growable: false),
    );
  }

  /// Instant provisional estimate while the road route request is in flight.
  RouteResult estimateQuick(GeoPlace from, GeoPlace to) => _straight(from, to);

  /// Straight-line km (fallback only). Prefer [RouteResult.distanceKm].
  double kilometers(GeoPlace from, GeoPlace to) {
    return _distance.as(
      LengthUnit.Kilometer,
      LatLng(from.latitude, from.longitude),
      LatLng(to.latitude, to.longitude),
    );
  }

  /// Suggested offer from **road** km when available.
  int suggestFareFromKm(double distanceKm) {
    final raw = 1500 + distanceKm * 120;
    return FarePolicy.normalize(
      raw.round(),
      minimum: FarePolicy.suggestedMinRwf,
    );
  }

  /// Sync suggest using haversine — prefer [suggestFareFromKm] after route().
  int suggestFare(GeoPlace from, GeoPlace to) {
    return suggestFareFromKm(kilometers(from, to));
  }

  RouteResult? _parseRoute(Map<String, dynamic> map) {
    final meters = (map['distance'] as num?)?.toDouble();
    final seconds = (map['duration'] as num?)?.toDouble();
    final geometry = map['geometry'];
    List<LatLng>? coords;
    if (geometry is String && geometry.isNotEmpty) {
      coords = decodePolyline(geometry);
    } else if (geometry is Map) {
      coords = ((geometry['coordinates'] as List?) ?? const [])
          .whereType<List>()
          .map(
            (pair) => LatLng(
              (pair[1] as num).toDouble(),
              (pair[0] as num).toDouble(),
            ),
          )
          .toList();
    }
    if (coords == null || coords.length < 2 || meters == null) {
      return null;
    }
    final km = meters / 1000.0;
    final minutes = seconds == null
        ? _minutesFromKm(km)
        : (seconds / 60.0).round().clamp(1, 24 * 60);
    return RouteResult(
      points: coords,
      distanceKm: _roundKm(km),
      durationMin: minutes,
      method: 'google_routes_two_wheeler',
    );
  }

  RouteResult _straight(GeoPlace from, GeoPlace to) {
    final km = kilometers(from, to);
    final roadish = km * 1.25;
    return RouteResult(
      points: [
        LatLng(from.latitude, from.longitude),
        LatLng(to.latitude, to.longitude),
      ],
      distanceKm: _roundKm(roadish),
      durationMin: _minutesFromKm(roadish),
      method: 'haversine_fallback',
    );
  }

  int _minutesFromKm(double km) {
    const speedKmh = 22.0;
    return (km / speedKmh * 60).round().clamp(1, 24 * 60);
  }

  double _roundKm(double km) => (km * 10).round() / 10.0;

  /// Geographic point halfway along [points] by road length.
  static LatLng? midpointAlong(List<LatLng> points) {
    return pointAlong(points, 0.5);
  }

  /// Finds a point on one route's branch that is furthest from the other
  /// routes. Returns null when the paths are effectively merged, so map
  /// labels don't stack on top of a shared road segment.
  static LatLng? distinctRouteLabelPoint(
    List<List<LatLng>> routes,
    int routeIndex, {
    double minimumSeparationMeters = 60,
  }) {
    if (routeIndex < 0 || routeIndex >= routes.length) return null;
    final route = routes[routeIndex];
    if (route.length < 2) return null;
    if (routes.length == 1) return midpointAlong(route);

    LatLng? bestPoint;
    var bestSeparation = 0.0;
    // Sample away from the exact endpoints, where route lines and endpoint
    // markers commonly converge.
    for (var sample = 1; sample < 20; sample++) {
      final point = pointAlong(route, sample / 20);
      if (point == null) continue;
      var nearestOtherRoute = double.infinity;
      for (var index = 0; index < routes.length; index++) {
        if (index == routeIndex || routes[index].length < 2) continue;
        nearestOtherRoute = math.min(
          nearestOtherRoute,
          distanceToPolylineMeters(point, routes[index]),
        );
      }
      if (nearestOtherRoute > bestSeparation) {
        bestSeparation = nearestOtherRoute;
        bestPoint = point;
      }
    }
    return bestSeparation >= minimumSeparationMeters ? bestPoint : null;
  }

  /// Geographic point at [fraction] of the route length, measured along roads.
  static LatLng? pointAlong(List<LatLng> points, double fraction) {
    if (points.length < 2) return null;
    const distance = Distance();
    double total = 0;
    for (var i = 1; i < points.length; i++) {
      total += distance(points[i - 1], points[i]);
    }
    if (total <= 0) {
      final index = (fraction.clamp(0.0, 1.0) * (points.length - 1)).round();
      return points[index];
    }
    final target = total * fraction.clamp(0.0, 1.0);
    var acc = 0.0;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      final seg = distance(a, b);
      if (acc + seg >= target) {
        final t = seg <= 0 ? 0.0 : (target - acc) / seg;
        return LatLng(
          a.latitude + (b.latitude - a.latitude) * t,
          a.longitude + (b.longitude - a.longitude) * t,
        );
      }
      acc += seg;
    }
    return points.last;
  }

  /// Returns the approximate distance from [point] to the nearest segment in
  /// [polyline]. Useful for detecting when a moving vehicle leaves its route.
  static double distanceToPolylineMeters(LatLng point, List<LatLng> polyline) {
    if (polyline.isEmpty) return double.infinity;
    if (polyline.length == 1) {
      return _distanceMeters(point, polyline.first);
    }

    var nearest = double.infinity;
    for (var i = 1; i < polyline.length; i++) {
      final distance = _distanceToSegmentMeters(
        point,
        polyline[i - 1],
        polyline[i],
      );
      if (distance < nearest) nearest = distance;
    }
    return nearest;
  }

  static double _distanceToSegmentMeters(LatLng point, LatLng a, LatLng b) {
    final scaleLng = 111320 * math.cos(point.latitude * math.pi / 180);
    const scaleLat = 111320.0;
    final px = (point.longitude - a.longitude) * scaleLng;
    final py = (point.latitude - a.latitude) * scaleLat;
    final bx = (b.longitude - a.longitude) * scaleLng;
    final by = (b.latitude - a.latitude) * scaleLat;
    final lengthSquared = bx * bx + by * by;
    if (lengthSquared <= 0) return math.sqrt(px * px + py * py);

    final t = ((px * bx + py * by) / lengthSquared).clamp(0.0, 1.0);
    final dx = px - bx * t;
    final dy = py - by * t;
    return math.sqrt(dx * dx + dy * dy);
  }

  static double _distanceMeters(LatLng a, LatLng b) {
    const earth = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final lat1 = a.latitude * math.pi / 180;
    final lat2 = b.latitude * math.pi / 180;
    final x =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) *
            math.cos(lat2) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * earth * math.asin(math.sqrt(x));
  }

  /// Google encoded polyline → [LatLng] list.
  static List<LatLng> decodePolyline(String encoded) {
    final points = <LatLng>[];
    var index = 0;
    var lat = 0;
    var lng = 0;
    while (index < encoded.length) {
      var result = 0;
      var shift = 0;
      int b;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      final dlat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lat += dlat;

      result = 0;
      shift = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      final dlng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
      lng += dlng;

      points.add(LatLng(lat / 1e5, lng / 1e5));
    }
    return points;
  }
}

class RouteStep {
  const RouteStep({
    required this.instruction,
    required this.distanceM,
    required this.durationS,
    this.location,
  });

  final String instruction;
  final double distanceM;
  final double durationS;
  final LatLng? location;
}

class RouteResult {
  const RouteResult({
    required this.points,
    required this.distanceKm,
    required this.durationMin,
    this.method = 'google_routes_two_wheeler',
    this.steps = const [],
    this.alternatives = const [],
  });

  final List<LatLng> points;
  final double distanceKm;
  final int durationMin;
  final String method;
  final List<RouteStep> steps;
  final List<RouteResult> alternatives;

  int get suggestedFare {
    final raw = 1500 + distanceKm * 120;
    return FarePolicy.normalize(
      raw.round(),
      minimum: FarePolicy.suggestedMinRwf,
    );
  }

  LatLng? get midpoint => RoutingService.midpointAlong(points);

  RouteResult copyWith({
    List<LatLng>? points,
    double? distanceKm,
    int? durationMin,
    String? method,
    List<RouteStep>? steps,
    List<RouteResult>? alternatives,
  }) {
    return RouteResult(
      points: points ?? this.points,
      distanceKm: distanceKm ?? this.distanceKm,
      durationMin: durationMin ?? this.durationMin,
      method: method ?? this.method,
      steps: steps ?? this.steps,
      alternatives: alternatives ?? this.alternatives,
    );
  }
}

class RouteQuote {
  const RouteQuote({required this.route, required this.fare});

  final RouteResult route;
  final FareEstimate fare;
}

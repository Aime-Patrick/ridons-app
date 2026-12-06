import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:ridons/data/services/routing_service.dart';

void main() {
  group('RoutingService.distinctRouteLabelPoint', () {
    test('anchors the label on a route-specific branch', () {
      final fastest = [
        const LatLng(-1.95, 30.06),
        const LatLng(-1.95, 30.061),
        const LatLng(-1.95, 30.062),
      ];
      final alternative = [
        const LatLng(-1.95, 30.06),
        const LatLng(-1.95, 30.061),
        const LatLng(-1.951, 30.062),
      ];

      final anchor = RoutingService.distinctRouteLabelPoint(
        [fastest, alternative],
        1,
      );

      expect(anchor, isNotNull);
      expect(
        RoutingService.distanceToPolylineMeters(anchor!, fastest),
        greaterThanOrEqualTo(60),
      );
      expect(
        RoutingService.distanceToPolylineMeters(anchor, alternative),
        lessThan(1),
      );
    });

    test('hides a route label when the alternatives are fully merged', () {
      final sharedRoute = [
        const LatLng(-1.95, 30.06),
        const LatLng(-1.95, 30.061),
        const LatLng(-1.95, 30.062),
      ];

      expect(
        RoutingService.distinctRouteLabelPoint(
          [sharedRoute, List<LatLng>.from(sharedRoute)],
          0,
        ),
        isNull,
      );
    });
  });
}

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:url_launcher/url_launcher.dart';

import '../../../domain/models/ride_offer.dart';
import '../../../data/services/compass_service.dart';
import '../../core/theme/ridons_colors.dart';
import '../../core/widgets/ridons_button.dart';
import '../../core/widgets/ridons_cancellation_sheet.dart';
import '../../core/widgets/ridons_notice.dart';
import '../../core/widgets/ridons_map_view.dart';
import '../../core/widgets/map_marker_info_sheet.dart';
import '../../core/widgets/ridons_route_endpoints.dart';
import '../../core/widgets/ridons_trip_sheet.dart';
import 'view_models/driver_home_view_model.dart';

class DriverTripView extends StatefulWidget {
  const DriverTripView({super.key, required this.viewModel});

  final DriverHomeViewModel viewModel;

  @override
  State<DriverTripView> createState() => _DriverTripViewState();
}

class _DriverTripViewState extends State<DriverTripView> {
  double _sheetFraction = 0.28;

  @override
  Widget build(BuildContext context) {
    final ride = widget.viewModel.ride;
    if (ride == null) return const SizedBox.shrink();
    final mapControlsBottom =
        MediaQuery.sizeOf(context).height * _sheetFraction + 12;
    return Stack(
      children: [
        _TripMap(
          viewModel: widget.viewModel,
          ride: ride,
          bottomControlsOffset: mapControlsBottom,
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Material(
                color: Colors.white,
                elevation: 3,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.viewModel.etaChip.tr(
                          namedArgs: {
                            'minutes': '${widget.viewModel.etaMinutes ?? ''}',
                          },
                        ),
                        style: const TextStyle(
                          color: RidonsColors.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (widget.viewModel.routeDistanceKm != null)
                        Text(
                          '${widget.viewModel.routeDistanceKm!.toStringAsFixed(1)} km',
                          style: const TextStyle(
                            color: RidonsColors.primary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: _TripSheet(
            viewModel: widget.viewModel,
            ride: ride,
            onSheetFraction: (f) {
              if ((f - _sheetFraction).abs() > 0.005) {
                setState(() => _sheetFraction = f);
              }
            },
          ),
        ),
      ],
    );
  }
}

class _TripMap extends StatefulWidget {
  const _TripMap({
    required this.viewModel,
    required this.ride,
    required this.bottomControlsOffset,
  });

  final DriverHomeViewModel viewModel;
  final ActiveRide ride;
  final double bottomControlsOffset;

  @override
  State<_TripMap> createState() => _TripMapState();
}

class _TripMapState extends State<_TripMap> {
  final RidonsMapController controller = RidonsMapController();
  final CompassService compassService = CompassService();
  var _followLocation = true;

  void _pauseLocationFollow() {
    if (_followLocation) setState(() => _followLocation = false);
  }

  void _recenterOnDriver() {
    final point = widget.viewModel.driverPoint;
    if (point == null) return;
    setState(() => _followLocation = true);
    try {
      controller.move(point, controller.zoom);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;
    final ride = widget.ride;
    final you = viewModel.driverPoint ?? ride.from;
    final dest = viewModel.stage == DriverStage.driving
        ? (viewModel.routePoints.length >= 2
              ? viewModel.routePoints.last
              : ride.to)
        : (viewModel.passengerPoint ?? ride.from);
    final points = viewModel.routePoints.length >= 2
        ? viewModel.routePoints
        : [you, dest];
    final showActualTrack = viewModel.actualTrackPoints.length >= 2;
    return RidonsMapView(
      controller: controller,
      center: you,
      initialZoom: 15.4,
      followLocation: _followLocation,
      allowHeadingFollow: true,
      allowTilt: true,
      followPoint: you,
      onRecenter: _recenterOnDriver,
      onMapInteraction: _pauseLocationFollow,
      deviceHeadingStream: compassService.headingStream,
      bottomControlsOffset: widget.bottomControlsOffset,
      polylines: {
        gmaps.Polyline(
          polylineId: const gmaps.PolylineId('driver-trip-route'),
          points: points.map(toGoogleLatLng).toList(),
          color: showActualTrack
              ? (Theme.of(context).brightness == Brightness.dark
                    ? const Color(0x88FFFFFF)
                    : const Color(0x66515A6B))
              : RidonsColors.primary,
          width: 6,
        ),
        if (showActualTrack)
          gmaps.Polyline(
            polylineId: const gmaps.PolylineId('driver-actual-track'),
            points: viewModel.actualTrackPoints.map(toGoogleLatLng).toList(),
            color: RidonsColors.primary,
            width: 5,
          ),
      },
      markers: {
        gmaps.Marker(
          markerId: const gmaps.MarkerId('driver-location'),
          position: toGoogleLatLng(you),
          icon: gmaps.BitmapDescriptor.defaultMarkerWithHue(
            gmaps.BitmapDescriptor.hueAzure,
          ),
          consumeTapEvents: true,
          onTap: () => showMapMarkerInfoSheet(
            context,
            title: 'driver',
            subtitle: viewModel.user.displayName,
            details: {
              'status': 'active'.tr(),
              'location':
                  '${you.latitude.toStringAsFixed(5)}, ${you.longitude.toStringAsFixed(5)}',
              'ride': ride.rideId,
            },
          ),
        ),
        gmaps.Marker(
          markerId: const gmaps.MarkerId('trip-destination'),
          position: toGoogleLatLng(dest),
          icon: gmaps.BitmapDescriptor.defaultMarkerWithHue(
            gmaps.BitmapDescriptor.hueRed,
          ),
          consumeTapEvents: true,
          onTap: () => showMapMarkerInfoSheet(
            context,
            title: 'dropoff_location',
            subtitle: ride.toName.isNotEmpty
                ? ride.toName
                : 'dropoff_location'.tr(),
            details: {
              'destination': ride.toName.isNotEmpty
                  ? ride.toName
                  : '${ride.to.latitude.toStringAsFixed(5)}, ${ride.to.longitude.toStringAsFixed(5)}',
              'ride': ride.rideId,
            },
          ),
        ),
      },
    );
  }
}

class _TripSheet extends StatefulWidget {
  const _TripSheet({
    required this.viewModel,
    required this.ride,
    required this.onSheetFraction,
  });

  final DriverHomeViewModel viewModel;
  final ActiveRide ride;
  final ValueChanged<double> onSheetFraction;

  @override
  State<_TripSheet> createState() => _TripSheetState();
}

class _TripSheetState extends State<_TripSheet> {
  final _controller = DraggableScrollableController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onSheet);
  }

  void _onSheet() {
    if (_controller.isAttached) {
      widget.onSheetFraction(_controller.size);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onSheet);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;
    final ride = widget.ride;
    final driving = viewModel.stage == DriverStage.driving;
    final arrived = viewModel.stage == DriverStage.arrived;
    return RidonsTripSheetHost(
      controller: _controller,
      initialChildSize: 0.28,
      minChildSize: 0.1,
      maxChildSize: 0.82,
      snapSizes: RidonsTripSheetHost.defaultSnapSizes,
      child: RidonsTripSheet(
        title: driving
            ? 'drive_to_destination'
            : arrived
            ? 'passenger_reached'
            : 'heading_to_passenger',
        trailing: Icon(
          driving || arrived ? Icons.route_rounded : Icons.lock_rounded,
          size: 18,
          color: RidonsColors.primary,
        ),
        decorate: false,
        body: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _PassengerCard(ride: ride),
            if (driving) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: RidonsButton(
                      label: 'cancel_trip_action',
                      variant: RidonsButtonVariant.secondary,
                      wrapLabel: true,
                      onPressed: () =>
                          _requestDriverCancellation(context, viewModel),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: RidonsButton(
                      label: 'complete_trip',
                      isLoading: viewModel.busy,
                      wrapLabel: true,
                      onPressed: viewModel.startTrip,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              RidonsButton(
                label: viewModel.sosBusy ? 'sending_sos' : 'send_sos',
                variant: RidonsButtonVariant.secondary,
                isLoading: viewModel.sosBusy,
                onPressed: () => _confirmSos(context, viewModel),
              ),
            ] else ...[
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _MetaCol(
                      label: 'agreed_fare',
                      value: '${ride.fare} Rwf',
                    ),
                  ),
                  Expanded(
                    child: _MetaCol(
                      label: 'payment_method',
                      value: _payLabel(ride.paymentMethod),
                      alignEnd: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          _requestDriverCancellation(context, viewModel),
                      icon: const Icon(Icons.close_rounded, size: 17),
                      label: Text(
                        'cancel_trip_action'.tr(),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: viewModel.busy ? null : viewModel.startTrip,
                      icon: Icon(
                        arrived
                            ? Icons.play_arrow_rounded
                            : Icons.location_on_outlined,
                        size: 18,
                      ),
                      label: Text(
                        arrived ? 'start_ride'.tr() : 'i_have_arrived'.tr(),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: RidonsColors.primary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _confirmSos(
    BuildContext context,
    DriverHomeViewModel viewModel,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('send_sos'.tr()),
        content: Text('sos_confirmation'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('send_sos'.tr()),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final sent = await viewModel.triggerSos();
    if (!context.mounted) return;
    if (sent) {
      RidonsNotice.success(context, 'sos_sent');
    } else {
      RidonsNotice.error(context, viewModel.sosError ?? 'could_not_send_sos');
    }
  }

  static String _payLabel(String raw) {
    return 'cash'.tr();
  }
}

class _MetaCol extends StatelessWidget {
  const _MetaCol({
    required this.label,
    required this.value,
    this.alignEnd = false,
  });

  final String label;
  final String value;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: alignEnd
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(
          label.tr(),
          textAlign: alignEnd ? TextAlign.right : TextAlign.left,
          style: TextStyle(color: context.ridonsMuted, fontSize: 12),
        ),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: alignEnd ? TextAlign.right : TextAlign.left,
          style: TextStyle(
            color: context.ridonsInk,
            fontWeight: FontWeight.w800,
            fontSize: 15,
          ),
        ),
      ],
    );
  }
}

class _PassengerCard extends StatelessWidget {
  const _PassengerCard({required this.ride});

  final ActiveRide ride;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.ridonsLine),
      ),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: context.ridonsFill,
                child: Text(
                  ride.passengerName.isEmpty ? 'P' : ride.passengerName[0],
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ride.passengerName.isEmpty
                          ? 'passenger'.tr()
                          : ride.passengerName,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: context.ridonsInk,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      '${_pax(ride.passengerId)}  ${ride.passengerPhone}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.ridonsMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Offstage(
            offstage: true,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: ride.fromName.isEmpty
                          ? 'pickup'.tr()
                          : ride.fromName,
                      style: const TextStyle(
                        color: RidonsColors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextSpan(
                      text: '  →  ',
                      style: TextStyle(color: context.ridonsMuted),
                    ),
                    TextSpan(
                      text: ride.toName.isEmpty ? 'dropoff'.tr() : ride.toName,
                      style: TextStyle(
                        color: context.ridonsInk,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          RidonsRouteEndpoints(
            pickup: ride.fromName.isEmpty ? 'pickup'.tr() : ride.fromName,
            destination: ride.toName.isEmpty ? 'dropoff'.tr() : ride.toName,
            pickupColor: RidonsColors.primary,
            destinationColor: context.ridonsInk,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: ride.passengerPhone.isEmpty
                      ? null
                      : () => launchUrl(
                          Uri(scheme: 'tel', path: ride.passengerPhone),
                        ),
                  icon: const Icon(Icons.call_outlined),
                  label: Text('call'.tr()),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: ride.passengerPhone.isEmpty
                      ? null
                      : () => launchUrl(
                          Uri(scheme: 'sms', path: ride.passengerPhone),
                        ),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: Text('message'.tr()),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _pax(String id) {
    final tail = id.contains('_') ? id.split('_').last : id;
    final cleaned = tail.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    if (cleaned.isEmpty) return '—';
    final few = cleaned.length <= 6
        ? cleaned
        : cleaned.substring(cleaned.length - 6);
    return 'PAX-${few.toUpperCase()}';
  }
}

Future<void> _requestDriverCancellation(
  BuildContext context,
  DriverHomeViewModel viewModel,
) async {
  final selection = await showCancellationReasonSheet(
    context: context,
    actor: 'driver',
    loadReasons: viewModel.cancellationReasons,
  );
  if (!context.mounted || selection == null) return;
  await viewModel.cancelTrip(
    reasonCode: selection.code,
    reasonLabel: selection.label,
    note: selection.note,
  );
}

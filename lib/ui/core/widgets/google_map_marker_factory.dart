import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;

import '../theme/ridons_colors.dart';

/// Produces native Google Maps bitmap markers using Ridons' map styling.
///
/// These are deliberately map markers (rather than Flutter overlays), so they
/// stay attached to their geographic coordinates while the map pans/zooms.
class GoogleMapMarkerFactory {
  GoogleMapMarkerFactory._();

  static Future<gmaps.BitmapDescriptor> endpoint({
    required Color color,
    Color centerColor = Colors.white,
  }) async {
    const size = Size(48, 58);
    return _render(size, 2, (canvas) {
      final pin = Path()
        ..moveTo(24, 56)
        ..cubicTo(19, 47, 5, 31, 5, 20)
        ..cubicTo(5, 9, 13, 3, 24, 3)
        ..cubicTo(35, 3, 43, 9, 43, 20)
        ..cubicTo(43, 31, 29, 47, 24, 56)
        ..close();
      canvas.drawShadow(pin, const Color(0x77000000), 3, true);
      canvas.drawPath(pin, Paint()..color = Colors.white);
      final inset = Path()
        ..moveTo(24, 52)
        ..cubicTo(19, 44, 9, 30, 9, 20)
        ..cubicTo(9, 11, 15, 7, 24, 7)
        ..cubicTo(33, 7, 39, 11, 39, 20)
        ..cubicTo(39, 30, 29, 44, 24, 52)
        ..close();
      canvas.drawPath(inset, Paint()..color = color);
      canvas.drawCircle(const Offset(24, 20), 8, Paint()..color = centerColor);
    });
  }

  static Future<gmaps.BitmapDescriptor> passenger() async {
    const size = Size(44, 44);
    return _render(size, 2, (canvas) {
      const center = Offset(22, 22);
      canvas.drawCircle(center, 17, Paint()..color = const Color(0x66000000));
      canvas.drawCircle(center, 14, Paint()..color = Colors.white);
      canvas.drawCircle(center, 11, Paint()..color = const Color(0xFF4285F4));
      canvas.drawCircle(
        const Offset(22, 18),
        3.5,
        Paint()..color = Colors.white,
      );
      final body = RRect.fromRectAndRadius(
        const Rect.fromLTRB(16, 22, 28, 30),
        const Radius.circular(5),
      );
      canvas.drawRRect(body, Paint()..color = Colors.white);
    });
  }

  static Future<gmaps.BitmapDescriptor> driver({bool assigned = false}) async {
    const size = Size(46, 46);
    return _render(size, 2, (canvas) {
      const center = Offset(23, 23);
      canvas.drawCircle(center, 18, Paint()..color = const Color(0x55000000));
      canvas.drawCircle(center, 16, Paint()..color = Colors.white);
      canvas.drawCircle(
        center,
        13,
        Paint()..color = assigned ? RidonsColors.primary : RidonsColors.navy,
      );
      final bike = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      canvas.drawCircle(const Offset(17.5, 26), 3.2, bike);
      canvas.drawCircle(const Offset(29, 26), 3.2, bike);
      final frame = Path()
        ..moveTo(17.5, 26)
        ..lineTo(21, 20)
        ..lineTo(25, 26)
        ..lineTo(29, 26)
        ..lineTo(25, 20)
        ..lineTo(22, 20);
      canvas.drawPath(frame, bike);
      canvas.drawLine(const Offset(21, 20), const Offset(19, 20), bike);
      canvas.drawLine(const Offset(25, 20), const Offset(27, 19), bike);
    });
  }

  static Future<gmaps.BitmapDescriptor> etaBadge({
    required String eta,
    bool alternative = false,
    bool dark = false,
  }) async {
    final etaPainter = TextPainter(
      text: TextSpan(
        text: eta,
        style: TextStyle(
          color: dark ? const Color(0xFFF7F8FA) : const Color(0xFF5F6368),
          fontSize: alternative ? 15 : 16,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    const height = 42.0;
    const tailHeight = 10.0;
    final width = (etaPainter.width + 32).clamp(72.0, 132.0).toDouble();
    final size = Size(width, height + tailHeight);
    const radius = 13.0;
    final tailX = width * 0.18;
    final badge = Path()
      ..moveTo(radius, 0)
      ..lineTo(width - radius, 0)
      ..quadraticBezierTo(width, 0, width, radius)
      ..lineTo(width, height - radius)
      ..quadraticBezierTo(width, height, width - radius, height)
      ..lineTo(tailX + 7, height)
      ..lineTo(tailX, height + tailHeight)
      ..lineTo(tailX - 1, height)
      ..lineTo(radius, height)
      ..quadraticBezierTo(0, height, 0, height - radius)
      ..lineTo(0, radius)
      ..quadraticBezierTo(0, 0, radius, 0)
      ..close();

    final descriptor = await _render(size, 2, (canvas) {
      canvas.drawShadow(
        badge,
        const Color(0x66000000),
        4,
        true,
      );
      canvas.drawPath(
        badge,
        Paint()..color = dark ? const Color(0xFF25282D) : Colors.white,
      );
      etaPainter.paint(
        canvas,
        Offset(16, (height - etaPainter.height) / 2),
      );
    });
    etaPainter.dispose();
    return descriptor;
  }

  static Future<gmaps.BitmapDescriptor> _render(
    Size size,
    double pixelRatio,
    void Function(Canvas canvas) paint,
  ) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);
    paint(canvas);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (size.width * pixelRatio).ceil(),
      (size.height * pixelRatio).ceil(),
    );
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    if (bytes == null) return gmaps.BitmapDescriptor.defaultMarker;
    return gmaps.BitmapDescriptor.bytes(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      imagePixelRatio: pixelRatio,
    );
  }
}

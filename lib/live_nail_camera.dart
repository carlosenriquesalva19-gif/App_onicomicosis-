import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as image_lib;

import 'nail_detection_painter.dart';
import 'yolo_service.dart';

class LiveNailCamera extends StatefulWidget {
  const LiveNailCamera({super.key});

  @override
  State<LiveNailCamera> createState() => _LiveNailCameraState();
}

class _LiveNailCameraState extends State<LiveNailCamera>
    with WidgetsBindingObserver {
  CameraController? _controller;
  NailDetectionResult? _detection;
  String _status = 'Iniciando cámara…';
  bool _initializing = true;
  bool _processingFrame = false;
  bool _capturing = false;
  bool _openingCamera = false;
  DateTime _nextFrameAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      final controller = _controller;
      _controller = null;
      if (controller != null) unawaited(controller.dispose());
    } else if (state == AppLifecycleState.resumed && _controller == null) {
      _initializeCamera();
    }
  }

  Future<void> _initializeCamera() async {
    if (_openingCamera) return;
    _openingCamera = true;
    if (mounted) {
      setState(() {
        _initializing = true;
        _status = 'Iniciando cámara…';
      });
    }
    CameraController? candidate;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw StateError('No hay cámaras disponibles.');
      final camera = cameras.firstWhere(
        (item) => item.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final format = defaultTargetPlatform == TargetPlatform.iOS
          ? ImageFormatGroup.bgra8888
          : ImageFormatGroup.yuv420;
      final controller = CameraController(
        camera,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: format,
      );
      candidate = controller;
      _controller = controller;
      await controller.initialize();
      if (!kIsWeb) {
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      }
      await controller.startImageStream(
        (frame) => unawaited(_processFrame(frame)),
      );
      if (mounted) {
        setState(() {
          _initializing = false;
          _status = 'Apunta a una uña; el recuadro aparecerá automáticamente.';
        });
      }
    } catch (error) {
      _controller = null;
      if (candidate != null) unawaited(candidate.dispose());
      if (mounted) {
        setState(() {
          _initializing = false;
          _status = 'No se pudo iniciar la cámara. Revisa sus permisos.';
        });
      }
      debugPrint('No se pudo iniciar la cámara de detección: $error');
    } finally {
      _openingCamera = false;
    }
  }

  Future<void> _processFrame(CameraImage frame) async {
    final now = DateTime.now();
    final controller = _controller;
    if (!mounted ||
        controller == null ||
        _processingFrame ||
        _capturing ||
        now.isBefore(_nextFrameAt)) {
      return;
    }
    _processingFrame = true;
    _nextFrameAt = now.add(const Duration(milliseconds: 350));
    try {
      final bytes = _encodeFrame(
        frame,
        controller.description.sensorOrientation,
      );
      final result = await YoloService.instance.detectNails(
        bytes,
        imageSize: 480,
      );
      if (mounted) {
        setState(() {
          _detection = result;
          _status = result.detections.isEmpty
              ? 'Buscando la uña… centra la mano y mejora la iluminación.'
              : 'Uña detectada. Mantén el teléfono quieto y toma la foto.';
        });
      }
      _nextFrameAt = DateTime.now().add(const Duration(milliseconds: 350));
    } catch (error) {
      if (mounted) {
        setState(() {
          _status =
              'No se pudo conectar automáticamente con el detector. '
              'Comprueba que el servidor esté encendido y el celular en la misma Wi-Fi.';
        });
      }
      _nextFrameAt = DateTime.now().add(const Duration(seconds: 5));
      debugPrint('Falló la detección en vivo: $error');
    } finally {
      _processingFrame = false;
    }
  }

  Uint8List _encodeFrame(CameraImage frame, int rotationDegrees) {
    if (frame.planes.isEmpty) {
      throw const FormatException('La cámara no envió datos de imagen.');
    }
    image_lib.Image image;
    if (frame.format.group == ImageFormatGroup.jpeg) {
      final decoded = image_lib.decodeImage(frame.planes.first.bytes);
      if (decoded == null) {
        throw const FormatException('No se pudo decodificar el cuadro.');
      }
      image = decoded;
    } else if (frame.format.group == ImageFormatGroup.bgra8888) {
      final plane = frame.planes.first;
      image = image_lib.Image(width: frame.width, height: frame.height);
      for (var y = 0; y < frame.height; y++) {
        final row = y * plane.bytesPerRow;
        for (var x = 0; x < frame.width; x++) {
          final index = row + x * 4;
          image.setPixelRgb(
            x,
            y,
            plane.bytes[index + 2],
            plane.bytes[index + 1],
            plane.bytes[index],
          );
        }
      }
    } else if (frame.format.group == ImageFormatGroup.yuv420) {
      if (frame.planes.length < 3) {
        throw const FormatException('Formato YUV de cámara incompleto.');
      }
      final yPlane = frame.planes[0];
      final uPlane = frame.planes[1];
      final vPlane = frame.planes[2];
      final uPixelStride = uPlane.bytesPerPixel ?? 1;
      final vPixelStride = vPlane.bytesPerPixel ?? 1;
      image = image_lib.Image(width: frame.width, height: frame.height);
      for (var y = 0; y < frame.height; y++) {
        final yRow = y * yPlane.bytesPerRow;
        final uvRow = (y ~/ 2) * uPlane.bytesPerRow;
        for (var x = 0; x < frame.width; x++) {
          final yValue = yPlane.bytes[yRow + x];
          final uvColumn = (x ~/ 2);
          final u = uPlane.bytes[uvRow + uvColumn * uPixelStride] - 128;
          final vRow = (y ~/ 2) * vPlane.bytesPerRow;
          final v = vPlane.bytes[vRow + uvColumn * vPixelStride] - 128;
          final c = math.max(0, yValue - 16);
          final red = ((298 * c + 409 * v + 128) >> 8).clamp(0, 255);
          final green = ((298 * c - 100 * u - 208 * v + 128) >> 8).clamp(
            0,
            255,
          );
          final blue = ((298 * c + 516 * u + 128) >> 8).clamp(0, 255);
          image.setPixelRgb(x, y, red, green, blue);
        }
      }
    } else {
      throw FormatException(
        'Formato de cámara no compatible: ${frame.format.group}.',
      );
    }

    final upright = rotationDegrees == 0
        ? image
        : image_lib.copyRotate(image, angle: rotationDegrees);
    final resized = upright.width > 480
        ? image_lib.copyResize(upright, width: 480)
        : upright;
    return Uint8List.fromList(image_lib.encodeJpg(resized, quality: 55));
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _capturing) {
      return;
    }
    setState(() => _capturing = true);
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
      final photo = await controller.takePicture();
      if (mounted) Navigator.of(context).pop(photo);
    } catch (error) {
      if (mounted) {
        setState(() {
          _capturing = false;
          _status = 'No se pudo tomar la foto. Inténtalo otra vez.';
        });
      }
      debugPrint('No se pudo tomar la foto: $error');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                  const Expanded(
                    child: Text(
                      'Enfoca la uña',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: _initializing || controller == null
                    ? const CircularProgressIndicator(color: Colors.white)
                    : ClipRect(
                        child: CameraPreview(
                          controller,
                          child: _detection == null
                              ? const SizedBox.expand()
                              : CustomPaint(
                                  painter: NailDetectionPainter(_detection!),
                                ),
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
              child: Text(
                _status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: IconButton.filled(
                onPressed: _initializing || _capturing || controller == null
                    ? null
                    : _capture,
                iconSize: 34,
                padding: const EdgeInsets.all(18),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF18D18B),
                  foregroundColor: Colors.white,
                ),
                icon: _capturing
                    ? const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 3,
                        ),
                      )
                    : const Icon(Icons.camera_alt),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

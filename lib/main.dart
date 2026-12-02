import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:image/image.dart' as image_lib;
import 'package:image_picker/image_picker.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:share_plus/share_plus.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

import 'admin_panel.dart';
import 'firebase_options.dart';
import 'live_nail_camera.dart';
import 'nail_detection_painter.dart';
import 'yolo_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  if (!kIsWeb) {
    await GoogleSignIn.instance.initialize();
  }
  if (defaultTargetPlatform == TargetPlatform.android) {
    await _ReminderNotifications.initialize();
  }
  runApp(const OnicoApp());
}

const navy = Color(0xFF064B91);
const ink = Color(0xFF172536);
const page = Color(0xFFF7F8FA);

enum _ProfilePhotoAction { camera, gallery, remove }

/// Firestore Web may deserialize binary fields as `List<dynamic>` instead of
/// `Uint8List`. Normalize both representations before passing them to
/// `Image.memory`.
Uint8List? _firestoreBytes(dynamic value) {
  if (value == null) {
    return null;
  }
  if (value is Uint8List) {
    return value;
  }
  if (value is List) {
    try {
      return Uint8List.fromList(
        value
            .map((byte) {
              if (byte is! num) {
                throw const FormatException('Invalid image byte');
              }
              return byte.toInt();
            })
            .toList(growable: false),
      );
    } on FormatException {
      return null;
    }
  }
  return null;
}

class OnicoApp extends StatelessWidget {
  const OnicoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'OnicoScan',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: page,
      colorScheme: ColorScheme.fromSeed(seedColor: navy),
      appBarTheme: const AppBarTheme(
        backgroundColor: page,
        foregroundColor: ink,
      ),
    ),
    home: const _AuthGate(),
  );
}

class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: FirebaseAuth.instance.userChanges(),
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting &&
          !snapshot.hasData) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final user = snapshot.data;
      if (user == null) return const LoginScreen();
      return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .snapshots(),
        builder: (context, profile) {
          if (profile.hasData &&
              profile.data!.exists &&
              profile.data!.data()?['status'] == 'suspended') {
            return const _SuspendedScreen();
          }
          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('admins')
                .doc(user.uid)
                .snapshots(),
            builder: (context, admin) {
              if (admin.connectionState == ConnectionState.waiting &&
                  !admin.hasData) {
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }
              final isAdmin =
                  admin.data?.exists == true &&
                  admin.data?.data()?['enabled'] == true;
              return isAdmin ? const AdminPanel() : const MainShell();
            },
          );
        },
      );
    },
  );
}

class _SuspendedScreen extends StatelessWidget {
  const _SuspendedScreen();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.pause_circle_outline, color: navy, size: 52),
            const SizedBox(height: 12),
            const Text(
              'Acceso suspendido',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Tu cuenta no puede usar OnicoScan en este momento. Contacta al equipo de soporte si necesitas ayuda.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.black54, height: 1.4),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () => FirebaseAuth.instance.signOut(),
              child: const Text('Cerrar sesión'),
            ),
          ],
        ),
      ),
    ),
  );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _hidePassword = true;
  bool _creatingAccount = false;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    setState(() => _busy = true);
    try {
      if (_creatingAccount) {
        final credential = await FirebaseAuth.instance
            .createUserWithEmailAndPassword(
              email: _email.text.trim(),
              password: _password.text,
            );
        await credential.user?.updateDisplayName(_name.text.trim());
      } else {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_authError(error.code))));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo conectar. Revisa tu conexión e inténtalo de nuevo.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _resetPassword() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Escribe tu correo válido para enviarte el enlace de recuperación.',
          ),
        ),
      );
      return;
    }
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Si existe una cuenta con ese correo, recibirás un enlace para cambiar la contraseña.',
            ),
          ),
        );
      }
    } on FirebaseAuthException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_authError(error.code))));
      }
    }
  }

  Future<void> _signInWithGoogle() async {
    setState(() => _busy = true);
    try {
      if (kIsWeb) {
        await FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider());
      } else {
        final googleUser = await GoogleSignIn.instance.authenticate();
        final googleAuth = googleUser.authentication;
        final credential = GoogleAuthProvider.credential(
          idToken: googleAuth.idToken,
        );
        await FirebaseAuth.instance.signInWithCredential(credential);
      }
    } on FirebaseAuthException catch (error) {
      if (mounted && error.code != 'popup-closed-by-user') {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_authError(error.code))));
      }
    } on GoogleSignInException catch (error) {
      if (mounted && error.code != GoogleSignInExceptionCode.canceled) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo iniciar sesión con Google. Revisa su configuración en Firebase.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo iniciar sesión con Google. Inténtalo de nuevo.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  String _authError(String code) => switch (code) {
    'email-already-in-use' => 'Ese correo ya tiene una cuenta. Inicia sesión.',
    'invalid-email' => 'El formato del correo no es válido.',
    'user-not-found' ||
    'wrong-password' ||
    'invalid-credential' => 'Correo o contraseña incorrectos.',
    'weak-password' => 'La contraseña es demasiado débil.',
    'too-many-requests' =>
      'Hubo muchos intentos. Espera un momento y vuelve a probar.',
    'network-request-failed' =>
      'No hay conexión. Revisa tu internet e inténtalo de nuevo.',
    'operation-not-allowed' =>
      'Activa Email/Password en Authentication, en la consola de Firebase.',
    _ => 'No se pudo completar la operación. Inténtalo de nuevo.',
  };

  void _toggleMode() {
    setState(() {
      _creatingAccount = !_creatingAccount;
      _formKey.currentState?.reset();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(26, 30, 26, 26),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        color: navy,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: const Icon(
                        Icons.spa_outlined,
                        color: Colors.white,
                        size: 32,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'OnicoScan',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: navy,
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    _creatingAccount
                        ? 'Crea tu cuenta para comenzar.'
                        : 'Inicia sesión para cuidar la salud de tus uñas.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFF586777),
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 34),
                  if (_creatingAccount) ...[
                    const Text(
                      'Nombre',
                      style: TextStyle(fontWeight: FontWeight.w600, color: ink),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.words,
                      autofillHints: const [AutofillHints.name],
                      decoration: _inputDecoration(
                        'Tu nombre',
                        Icons.person_outline,
                      ),
                      validator: (value) =>
                          _creatingAccount && (value?.trim().isEmpty ?? true)
                          ? 'Escribe tu nombre.'
                          : null,
                    ),
                    const SizedBox(height: 18),
                  ],
                  const Text(
                    'Correo electrónico',
                    style: TextStyle(fontWeight: FontWeight.w600, color: ink),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    decoration: _inputDecoration(
                      'tunombre@correo.com',
                      Icons.mail_outline,
                    ),
                    validator: (value) {
                      final email = value?.trim() ?? '';
                      if (email.isEmpty ||
                          !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                              .hasMatch(email)) {
                        return 'Escribe un correo válido.';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Contraseña',
                    style: TextStyle(fontWeight: FontWeight.w600, color: ink),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _password,
                    obscureText: _hidePassword,
                    autofillHints: const [AutofillHints.password],
                    decoration:
                        _inputDecoration(
                          'Mínimo 6 caracteres',
                          Icons.lock_outline,
                        ).copyWith(
                          suffixIcon: IconButton(
                            tooltip: _hidePassword
                                ? 'Mostrar contraseña'
                                : 'Ocultar contraseña',
                            onPressed: () =>
                                setState(() => _hidePassword = !_hidePassword),
                            icon: Icon(
                              _hidePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                    validator: (value) => (value?.length ?? 0) < 6
                        ? 'Usa al menos 6 caracteres.'
                        : null,
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (!_creatingAccount)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _busy ? null : _resetPassword,
                        child: const Text('¿Olvidaste tu contraseña?'),
                      ),
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: _busy ? null : _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: navy,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              _creatingAccount
                                  ? 'Crear cuenta'
                                  : 'Iniciar sesión',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'o continúa con',
                          style: TextStyle(
                            color: Colors.blueGrey.shade600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 50,
                    child: OutlinedButton(
                      onPressed: _busy ? null : _signInWithGoogle,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ink,
                        backgroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFFDCE2E8)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'G',
                                  style: TextStyle(
                                    color: Color(0xFF4285F4),
                                    fontSize: 21,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                SizedBox(width: 10),
                                Text(
                                  'Continuar con Google',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: _busy ? null : _toggleMode,
                    child: Text(
                      _creatingAccount
                          ? '¿Ya tienes cuenta? Inicia sesión'
                          : '¿No tienes cuenta? Regístrate',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  InputDecoration _inputDecoration(String hint, IconData icon) =>
      InputDecoration(
        hintText: hint,
        prefixIcon: Icon(icon, color: const Color(0xFF65778A)),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFDCE2E8)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFDCE2E8)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: navy, width: 1.5),
        ),
      );
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tab = 0;
  XFile? _photo;
  String _selectedNail = 'Mano derecha · pulgar';
  bool _savingScan = false;
  bool _analyzing = false;
  bool _detectingNail = false;
  YoloPrediction? _currentPrediction;
  NailDetectionResult? _nailDetection;
  String? _nailDetectionError;
  final _picker = ImagePicker();
  String? _notice;

  @override
  void initState() {
    super.initState();
    _recordAppOpen();
  }

  Future<void> _recordAppOpen() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }
    final profile = FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid);
    try {
      final existing = await profile.get();
      final name = user.displayName?.trim() ?? '';
      if (!existing.exists) {
        await profile.set({
          'email': user.email,
          'name': name,
          'status': 'active',
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      } else {
        await profile.update({
          'email': user.email,
          'name': name.isEmpty ? (existing.data()?['name'] ?? '') : name,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      await FirebaseFirestore.instance.collection('app_events').add({
        'userId': user.uid,
        'type': 'app_open',
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      debugPrint('No se pudo registrar la apertura de la app: $error');
    }
  }

  Future<void> _recordAppError(String message) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }
    try {
      await FirebaseFirestore.instance.collection('app_errors').add({
        'userId': user.uid,
        'message': message,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      debugPrint('No se pudo guardar el reporte de error: $error');
    }
  }

  Future<void> _choosePhoto(ImageSource source) async {
    final continueToPicker = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Consejos para la foto'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('• Usa luz clara y evita sombras.'),
            SizedBox(height: 8),
            Text('• Enfoca una sola uña y mantén el teléfono quieto.'),
            SizedBox(height: 8),
            Text('• Retira esmalte o uñas postizas antes de fotografiar.'),
            SizedBox(height: 8),
            Text('• No incluyas el rostro ni otros datos personales.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
    if (!mounted || continueToPicker != true) return;
    try {
      final photo = source == ImageSource.camera
          ? await Navigator.of(context).push<XFile>(
              MaterialPageRoute(
                builder: (_) => const LiveNailCamera(),
                fullscreenDialog: true,
              ),
            )
          : await _picker.pickImage(
              source: source,
              imageQuality: 75,
              maxWidth: 1000,
            );
      if (photo != null && mounted) {
        setState(() {
          _photo = photo;
          _notice = null;
          _currentPrediction = null;
          _nailDetection = null;
          _nailDetectionError = null;
          _detectingNail = true;
          _tab = 1;
        });
        await _detectNail(photo);
      }
    } catch (_) {
      await _recordAppError('No se pudo abrir la cámara o galería.');
      if (mounted) {
        setState(
          () => _notice = 'No se pudo abrir la imagen. Revisa los permisos e inténtalo de nuevo.',
        );
      }
    }
  }

  Future<void> _detectNail(XFile photo) async {
    try {
      final compressed = await _compressPhoto(photo);
      final detection = await YoloService.instance.detectNails(compressed);
      if (mounted && _photo?.path == photo.path) {
        setState(() {
          _detectingNail = false;
          _nailDetection = detection;
          _nailDetectionError = null;
        });
      }
    } catch (error) {
      if (mounted && _photo?.path == photo.path) {
        setState(() {
          _detectingNail = false;
          _nailDetectionError =
              'No se pudo conectar con el detector. '
              'Verifica que el servidor esté abierto y que el celular y la PC '
              'estén en la misma red Wi-Fi.';
        });
        debugPrint('No se pudo detectar la uña: $error');
      }
    }
  }

  Future<Uint8List> _compressPhoto(XFile photo) async {
    final decoded = image_lib.decodeImage(await photo.readAsBytes());
    if (decoded == null) {
      throw const FormatException('No se pudo leer la foto.');
    }
    final resized = decoded.width > 800
        ? image_lib.copyResize(decoded, width: 800)
        : decoded;
    return Uint8List.fromList(image_lib.encodeJpg(resized, quality: 65));
  }

  Future<void> _analyzeWithYolo() async {
    final photo = _photo;
    if (photo == null) return;
    setState(() {
      _analyzing = true;
      _notice = null;
    });
    try {
      final compressed = await _compressPhoto(photo);
      final pred = await YoloService.instance.predict(compressed);
      if (mounted) {
        setState(() {
          _analyzing = false;
          _currentPrediction = pred;
          _notice = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _analyzing = false;
          _notice = 'No se pudo analizar la foto con el modelo YOLOv8.';
        });
      }
    }
  }

  void _cancelEvaluation() {
    setState(() {
      _photo = null;
      _currentPrediction = null;
      _nailDetection = null;
      _nailDetectionError = null;
      _detectingNail = false;
      _notice = null;
    });
  }

  Future<void> _saveScanToHistory() async {
    final user = FirebaseAuth.instance.currentUser;
    final photo = _photo;
    if (user == null || photo == null) return;
    setState(() {
      _savingScan = true;
      _notice = null;
    });
    var saveStage = 'preparar la foto';
    try {
      final compressed = await _compressPhoto(photo);
      if (compressed.length > 700 * 1024) {
        throw const FormatException(
          'La foto sigue siendo muy pesada. Toma otra con menos resolución.',
        );
      }

      saveStage = 'guardar la evaluación en tu historial';
      final payload = <String, dynamic>{
        'photoBytes': compressed,
        'nail': _selectedNail,
        'createdAt': FieldValue.serverTimestamp(),
        'modelStatus': _currentPrediction != null
            ? 'analyzed'
            : 'not_integrated',
      };
      if (_currentPrediction != null) {
        payload['diagnosis'] = _currentPrediction!.diagnosis;
        payload['confidence'] = _currentPrediction!.confidence;
        payload['probabilities'] = _currentPrediction!.probabilities;
        payload['inferenceMs'] = _currentPrediction!.inferenceMs;
      }

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('scans')
          .add(payload);

      if (mounted) {
        final noticeMsg = _currentPrediction != null
            ? '¡Foto guardada con análisis de IA (${_currentPrediction!.labelEs}) en tu historial!'
            : 'Foto guardada en tu historial.';
        setState(() {
          _photo = null;
          _currentPrediction = null;
          _savingScan = false;
          _notice = noticeMsg;
          _tab = 2;
        });
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(() {
          _savingScan = false;
          _notice = error.code == 'permission-denied'
              ? 'Firestore no autorizó $saveStage (${error.code}). Comprueba que has iniciado sesión con tu cuenta activa.'
              : 'No se pudo guardar la foto. Comprueba tu conexión e inténtalo otra vez.';
        });
      }
      debugPrint(
        'No se pudo $saveStage en Firestore (${error.code}): ${error.message}',
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _savingScan = false;
          _notice = error is FormatException ? error.message : 'No se pudo preparar la foto. Elige otra imagen e inténtalo de nuevo.';
        });
      }
    }
  }

  Future<void> _openSupportRequest() async {
    final message = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Contactar soporte'),
        content: TextField(
          controller: message,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: 'Cuéntanos qué problema tienes.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, message.text.trim().isNotEmpty),
            child: const Text('Enviar'),
          ),
        ],
      ),
    );
    if (send == true && message.text.trim().isNotEmpty) {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        await FirebaseFirestore.instance.collection('support_requests').add({
          'userId': user.uid,
          'email': user.email,
          'message': message.text.trim(),
          'status': 'open',
          'createdAt': FieldValue.serverTimestamp(),
        });
        if (mounted) {
          _showMessage('Tu solicitud fue enviada a soporte.');
        }
      }
    }
    message.dispose();
  }

  Future<void> _editProfileName() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _EditNameDialog(initialName: user.displayName ?? ''),
    );
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await user.updateDisplayName(name);
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'name': name,
        'email': user.email,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      await user.reload();
      if (mounted) setState(() {});
    } catch (error) {
      debugPrint('No se pudo actualizar el perfil: $error');
      if (mounted) {
        _showMessage('No se pudo guardar el nombre. Inténtalo otra vez.');
      }
    }
  }

  Future<void> _changeProfilePhoto({required bool hasPhoto}) async {
    final action = await showModalBottomSheet<_ProfilePhotoAction>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Tomar una foto'),
              onTap: () =>
                  Navigator.pop(sheetContext, _ProfilePhotoAction.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Elegir de la galería'),
              onTap: () =>
                  Navigator.pop(sheetContext, _ProfilePhotoAction.gallery),
            ),
            if (hasPhoto)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text('Eliminar foto'),
                onTap: () =>
                    Navigator.pop(sheetContext, _ProfilePhotoAction.remove),
              ),
          ],
        ),
      ),
    );
    if (action == null) return;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    if (action == _ProfilePhotoAction.remove) {
      try {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .update({
              'profilePhotoBytes': FieldValue.delete(),
              'updatedAt': FieldValue.serverTimestamp(),
            });
        if (mounted) _showMessage('Foto de perfil eliminada.');
      } catch (error) {
        debugPrint('No se pudo eliminar la foto de perfil: $error');
        if (mounted) {
          _showMessage('No se pudo eliminar la foto. Inténtalo otra vez.');
        }
      }
      return;
    }

    try {
      final photo = await _picker.pickImage(
        source: action == _ProfilePhotoAction.camera
            ? ImageSource.camera
            : ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1200,
      );
      if (photo == null) return;
      final bytes = await _compressProfilePhoto(photo);
      final profile = FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid);
      final existing = await profile.get();
      if (existing.exists) {
        await profile.update({
          'profilePhotoBytes': bytes,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } else {
        await profile.set({
          'email': user.email,
          'name': user.displayName?.trim() ?? '',
          'status': 'active',
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          'profilePhotoBytes': bytes,
        }, SetOptions(merge: true));
      }
      if (mounted) _showMessage('Foto de perfil guardada.');
    } catch (error) {
      debugPrint('No se pudo elegir la foto de perfil: $error');
      if (mounted) {
        _showMessage(
          error is FirebaseException && error.code == 'permission-denied'
              ? 'Firestore no permitió guardar la foto. Publica las reglas actualizadas y vuelve a intentarlo.'
              : error is FormatException
              ? error.message
              : 'No se pudo guardar la foto. Inténtalo otra vez.',
        );
      }
    }
  }

  Future<Uint8List> _compressProfilePhoto(XFile photo) async {
    final decoded = image_lib.decodeImage(await photo.readAsBytes());
    if (decoded == null) {
      throw const FormatException('No se pudo leer la foto seleccionada.');
    }

    final longestSide = decoded.width > decoded.height
        ? decoded.width
        : decoded.height;
    final resized = longestSide > 512
        ? image_lib.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? 512 : null,
            height: decoded.height > decoded.width ? 512 : null,
          )
        : decoded;

    for (final quality in [80, 70, 60, 50, 40]) {
      final bytes = Uint8List.fromList(
        image_lib.encodeJpg(resized, quality: quality),
      );
      if (bytes.lengthInBytes <= 256 * 1024) return bytes;
    }
    throw const FormatException(
      'La imagen es demasiado pesada. Elige otra foto.',
    );
  }

  Future<void> _requestPrivacyAction(String type) async {
    final action = type == 'delete_account'
        ? 'solicitar la eliminación de tu cuenta y datos'
        : 'solicitar una copia de tus datos';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Solicitud de privacidad'),
        content: Text('¿Deseas $action? El equipo revisará la solicitud.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Enviar solicitud'),
          ),
        ],
      ),
    );
    if (confirm != true) {
      return;
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return;
    }
    await FirebaseFirestore.instance.collection('privacy_requests').add({
      'userId': user.uid,
      'email': user.email,
      'type': type,
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
    if (mounted) {
      _showMessage('Tu solicitud fue enviada.');
    }
  }

  Widget _adminEntry() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('admins')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData ||
            !snapshot.data!.exists ||
            snapshot.data!.data()?['enabled'] != true) {
          return const SizedBox.shrink();
        }
        return ListTile(
          leading: const Icon(Icons.admin_panel_settings_outlined, color: navy),
          title: const Text('Panel de administración'),
          subtitle: const Text('Gestión de OnicoScan'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const AdminPanel())),
        );
      },
    );
  }

  Widget _mySupportRequests() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('support_requests')
          .where('userId', isEqualTo: user.uid)
          .limit(10)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                'Mis consultas a soporte',
                style: TextStyle(fontWeight: FontWeight.w700, color: ink),
              ),
            ),
            ...snapshot.data!.docs.map((doc) {
              final data = doc.data();
              final response = data['response'] as String?;
              return ListTile(
                dense: true,
                leading: const Icon(Icons.chat_bubble_outline, color: navy),
                title: Text(
                  data['status'] == 'completed' ? 'Respondida' : 'En revisión',
                ),
                subtitle: Text(
                  response?.isNotEmpty == true
                      ? response!
                      : data['message'] as String? ?? '',
                ),
              );
            }),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [_home(), _newScan(), _history(), _profile()];
    return Scaffold(
      appBar: _tab == 0
          ? AppBar(
              titleSpacing: 20,
              title: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.spa_outlined,
                      color: navy,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'OnicoScan',
                    style: TextStyle(
                      fontSize: 18,
                      color: navy,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  onPressed: () => setState(() => _tab = 2),
                  icon: const Icon(Icons.notifications_none_outlined),
                ),
                IconButton(
                  tooltip: 'Abrir perfil',
                  onPressed: () => setState(() => _tab = 3),
                  padding: const EdgeInsets.only(right: 18),
                  icon: _homeProfileAvatar(),
                ),
              ],
            )
          : AppBar(
              title: Text(
                ['', 'Nueva evaluación', 'Historial', 'Perfil'][_tab],
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
      body: SafeArea(
        child: IndexedStack(index: _tab, children: pages),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFE4EFFA),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Inicio',
          ),
          NavigationDestination(
            icon: Icon(Icons.add_a_photo_outlined),
            selectedIcon: Icon(Icons.add_a_photo),
            label: 'Escanear',
          ),
          NavigationDestination(
            icon: Icon(Icons.history),
            selectedIcon: Icon(Icons.history),
            label: 'Historial',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Perfil',
          ),
        ],
      ),
    );
  }

  Widget _homeProfileAvatar() {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return const CircleAvatar(
        radius: 16,
        backgroundColor: Color(0xFFDCE6EC),
        child: Icon(Icons.person_outline, size: 19, color: navy),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        final bytes = _firestoreBytes(
          snapshot.data?.data()?['profilePhotoBytes'],
        );
        final ImageProvider? image = bytes != null
            ? MemoryImage(bytes)
            : user.photoURL != null
            ? NetworkImage(user.photoURL!)
            : null;
        return CircleAvatar(
          radius: 16,
          backgroundColor: const Color(0xFFDCE6EC),
          backgroundImage: image,
          child: image == null
              ? const Icon(Icons.person_outline, size: 19, color: navy)
              : null,
        );
      },
    );
  }

  Widget _home() => ListView(
    padding: const EdgeInsets.fromLTRB(22, 16, 22, 24),
    children: [
      Text(
        '¡Te damos la bienvenida, ${_welcomeName()}!',
        style: const TextStyle(
          fontSize: 27,
          height: 1.2,
          color: ink,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Nos alegra acompañarte en el cuidado de tus uñas.',
        style: TextStyle(fontSize: 15, color: Color(0xFF455365)),
      ),
      const SizedBox(height: 24),
      Row(
        children: [
          Expanded(
            child: _summaryCard(
              Icons.history,
              'Última evaluación',
              'Sin evaluaciones',
              const Color(0xFFECEDEF),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _summaryCard(
              Icons.trending_up,
              'Tu progreso',
              'Aún sin datos',
              const Color(0xFF7AF28B),
            ),
          ),
        ],
      ),
      const SizedBox(height: 22),
      SizedBox(
        height: 52,
        child: FilledButton.icon(
          onPressed: () => setState(() {
            _tab = 1;
            _notice = null;
          }),
          icon: const Icon(Icons.add_a_photo_outlined),
          label: const Text(
            'Iniciar evaluación',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: navy,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ),
      const SizedBox(height: 28),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text(
            'Evaluaciones recientes',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _tab = 2),
            child: const Text('Ver todas'),
          ),
        ],
      ),
      const SizedBox(height: 6),
      _recentScansHome(),
      const SizedBox(height: 24),
      const Text(
        'Consejos de cuidado',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ink),
      ),
      const SizedBox(height: 12),
      _publishedTips(),
      _publishedAnnouncements(),
      const SizedBox(height: 14),
      const Text(
        'La app ofrece información orientativa y no sustituye una consulta profesional.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11, color: Colors.black54),
      ),
    ],
  );

  Widget _recentScansHome() =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _userCollection('scans')
            .orderBy('createdAt', descending: true)
            .limit(2)
            .snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return _emptyCard(
              Icons.document_scanner_outlined,
              'Todavía no hay fotos',
              'Guarda una foto desde Nueva evaluación para empezar.',
            );
          }
          final docs = snapshot.data!.docs;
          return Column(
            children: [
              for (var i = 0; i < docs.length; i++) _recentScanCard(docs, i),
            ],
          );
        },
      );

  Widget _recentScanCard(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    int index,
  ) {
    final scan = docs[index];
    final data = scan.data();
    final bytes = _firestoreBytes(data['photoBytes']);
    final timestamp = data['createdAt'] as Timestamp?;
    final date = timestamp?.toDate().toLocal();
    final dateLabel = date == null
        ? 'Fecha pendiente'
        : '${date.day.toString().padLeft(2, '0')}/'
              '${date.month.toString().padLeft(2, '0')}/${date.year}';

    final diagnosis = data['diagnosis'] as String?;
    final confidence = (data['confidence'] as num?)?.toDouble();
    final modelStatus = data['modelStatus'] as String?;

    Color stripeColor = const Color(0xFF32866B);
    String statusSubtitle = 'Foto guardada · Sin análisis automático';
    String confidenceBadge = '';

    if (diagnosis != null && modelStatus == 'analyzed') {
      final confPct = ((confidence ?? 1.0) * 100).toStringAsFixed(0);
      confidenceBadge = '$confPct% Confianza';
      switch (diagnosis.toLowerCase()) {
        case 'healthy':
          stripeColor = const Color(0xFF10B981);
          statusSubtitle = 'Sana, sin signos de infección.';
          break;
        case 'onychomycosis':
          stripeColor = const Color(0xFFF59E0B);
          statusSubtitle = 'Probable infección por hongos.';
          break;
        case 'psoriasis':
          stripeColor = const Color(0xFF8B5CF6);
          statusSubtitle = 'Signos compatibles con psoriasis.';
          break;
      }
    }

    return Container(
      height: 82,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F2F3),
        borderRadius: BorderRadius.circular(11),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Container(width: 3, color: stripeColor),
          const SizedBox(width: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: bytes == null
                ? Container(
                    width: 52,
                    height: 52,
                    color: Colors.white,
                    child: const Icon(
                      Icons.image_outlined,
                      color: Color(0xFF758391),
                    ),
                  )
                : Image.memory(
                    bytes,
                    width: 52,
                    height: 52,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: 52,
                      height: 52,
                      color: Colors.white,
                      child: const Icon(
                        Icons.broken_image_outlined,
                        color: Color(0xFF758391),
                      ),
                    ),
                  ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        data['nail'] as String? ?? 'Uña sin especificar',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (confidenceBadge.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      Text(
                        confidenceBadge,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: stripeColor,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  statusSubtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: confidenceBadge.isNotEmpty
                        ? const Color(0xFF384756)
                        : const Color(0xFF586777),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  dateLabel,
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFF586777),
                  ),
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            onSelected: (action) {
              if (action == 'share') _shareScanSummary(scan);
              if (action == 'delete') _deleteScan(scan);
              if (action == 'compare' && index + 1 < docs.length) {
                _showScanComparison(data, docs[index + 1].data());
              }
            },
            itemBuilder: (_) => [
              if (index + 1 < docs.length)
                const PopupMenuItem(
                  value: 'compare',
                  child: Text('Comparar con la foto anterior'),
                ),
              const PopupMenuItem(
                value: 'share',
                child: Text('Compartir resumen'),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Text('Eliminar foto'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _publishedAnnouncements() =>
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance
            .collection('announcements')
            .where('published', isEqualTo: true)
            .limit(3)
            .snapshots(),
        builder: (context, snapshot) {
          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return const SizedBox.shrink();
          }
          final docs = snapshot.data!.docs;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 22),
              const Text(
                'Avisos',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 190,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: docs.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, index) {
                    final data = docs[index].data();
                    return _announcementCard(
                      data,
                      onTap: () => _openContentDetail(data, isTip: false),
                    );
                  },
                ),
              ),
            ],
          );
        },
      );

  Widget _announcementCard(
    Map<String, dynamic> data, {
    required VoidCallback onTap,
  }) {
    final title = data['title'] as String? ?? 'Aviso';
    final body = data['body'] as String? ?? '';
    final mediaType = data['mediaType'] as String? ?? 'none';
    final mediaBytes = _firestoreBytes(data['mediaBytes']);
    final mediaUrl = data['mediaUrl'] as String? ?? '';
    final uri = Uri.tryParse(mediaUrl.trim());
    final validUrl =
        uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;

    Widget media;
    if (mediaType == 'image' && mediaBytes != null) {
      media = Image.memory(
        mediaBytes,
        width: double.infinity,
        height: 112,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _announcementMediaPlaceholder(),
      );
    } else if (mediaType == 'image' && validUrl) {
      media = Image.network(
        uri.toString(),
        width: double.infinity,
        height: 112,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _announcementMediaPlaceholder(),
      );
    } else if (mediaType == 'video') {
      media = Container(
        height: 112,
        color: const Color(0xFFE4EDF5),
        child: const Center(
          child: Icon(Icons.play_circle_fill, color: navy, size: 52),
        ),
      );
    } else {
      media = _announcementMediaPlaceholder();
    }

    return SizedBox(
      width: 220,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                height: 112,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    media,
                    if (mediaType == 'video')
                      const Positioned(
                        left: 10,
                        bottom: 8,
                        child: Text(
                          'Video',
                          style: TextStyle(
                            color: navy,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(11, 9, 11, 2),
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(11, 0, 11, 8),
                child: Text(
                  body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF586777),
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _announcementMediaPlaceholder() => Container(
    height: 112,
    color: const Color(0xFFE4EDF5),
    child: const Center(
      child: Icon(Icons.notifications_none, color: navy, size: 40),
    ),
  );

  Widget _publishedTips() => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('care_tips')
        .where('published', isEqualTo: true)
        .limit(10)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Text(
          'No se pudieron cargar los consejos.',
          style: TextStyle(color: Colors.black54),
        );
      }
      if (!snapshot.hasData) {
        return const LinearProgressIndicator();
      }
      if (snapshot.data!.docs.isEmpty) {
        return Row(
          children: [
            Expanded(
              child: _tipCard(
                Icons.water_drop_outlined,
                'Mantén las uñas limpias y secas',
                const Color(0xFFE0EBE8),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _tipCard(
                Icons.content_cut_outlined,
                'Usa tus propios utensilios',
                const Color(0xFFE8E8E2),
              ),
            ),
          ],
        );
      }
      final docs = snapshot.data!.docs;
      return Column(
        children: [
          for (var i = 0; i < docs.length; i++)
            _compactContentCard(
              data: docs[i].data(),
              isTip: true,
              index: i,
              onTap: () => _openContentDetail(docs[i].data(), isTip: true),
            ),
        ],
      );
    },
  );

  Widget _compactContentCard({
    required Map<String, dynamic> data,
    required bool isTip,
    required VoidCallback onTap,
    int index = 0,
  }) {
    final title = data['title'] as String? ?? (isTip ? 'Consejo' : 'Aviso');
    final stripeColor = isTip ? const Color(0xFF32866B) : navy;

    return Container(
      height: 82,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F2F3),
        borderRadius: BorderRadius.circular(11),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Row(
            children: [
              Container(width: 3, color: stripeColor),
              const SizedBox(width: 9),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: _compactThumbnail(data, isTip),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.chevron_right,
                color: Color(0xFF758391),
                size: 20,
              ),
              const SizedBox(width: 10),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compactThumbnail(Map<String, dynamic> data, bool isTip) {
    final mediaBytes = _firestoreBytes(data['mediaBytes']);
    final mediaUrl = data['mediaUrl'] as String? ?? '';
    final mediaType = data['mediaType'] as String? ?? 'none';
    final uri = Uri.tryParse(mediaUrl.trim());
    final hasValidUrl =
        mediaType == 'image' &&
        uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;

    if (mediaType == 'image' && mediaBytes != null) {
      return Image.memory(
        mediaBytes,
        width: 52,
        height: 52,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _thumbnailPlaceholder(isTip),
      );
    }
    if (hasValidUrl) {
      return Image.network(
        uri.toString(),
        width: 52,
        height: 52,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _thumbnailPlaceholder(isTip),
      );
    }
    return _thumbnailPlaceholder(isTip);
  }

  Widget _thumbnailPlaceholder(bool isTip) => Container(
    width: 52,
    height: 52,
    color: Colors.white,
    child: Icon(
      isTip ? Icons.lightbulb_outline : Icons.notifications_none,
      color: const Color(0xFF758391),
      size: 24,
    ),
  );

  void _openContentDetail(Map<String, dynamic> data, {required bool isTip}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _PublishedContentDetailPage(data: data, isTip: isTip),
      ),
    );
  }

  String _welcomeName() {
    final user = FirebaseAuth.instance.currentUser;
    final fullName = user?.displayName?.trim();
    if (fullName != null && fullName.isNotEmpty) {
      return fullName.split(RegExp(r'\s+')).first;
    }

    final emailName = user?.email
        ?.split('@')
        .first
        .replaceAll(RegExp(r'[._-]+'), ' ')
        .trim();
    if (emailName == null || emailName.isEmpty) return 'bienvenido';
    return emailName
        .split(RegExp(r'\s+'))
        .map(
          (part) => part.isEmpty
              ? part
              : '${part[0].toUpperCase()}${part.substring(1)}',
        )
        .first;
  }

  Widget _summaryCard(IconData icon, String title, String value, Color color) =>
      Container(
        height: 94,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: navy),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: ink),
                  ),
                ),
              ],
            ),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
          ],
        ),
      );

  Widget _emptyCard(IconData icon, String title, String subtitle) => Container(
    padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFE8EBEF)),
    ),
    child: Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: const Color(0xFFEAF1F7),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: navy),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w700, color: ink),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _tipCard(IconData icon, String text, Color color) => Container(
    height: 110,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Icon(icon, color: navy, size: 23),
        Text(
          text,
          style: const TextStyle(
            fontSize: 12,
            height: 1.25,
            fontWeight: FontWeight.w600,
            color: ink,
          ),
        ),
      ],
    ),
  );

  Widget _newScan() => ListView(
    padding: const EdgeInsets.all(22),
    children: [
      const Text(
        'Guía para la foto: usa luz clara, enfoca una sola uña, mantén el teléfono quieto y evita esmalte o uñas postizas.',
        style: TextStyle(color: Color(0xFF455365), height: 1.45),
      ),
      const SizedBox(height: 18),
      Container(
        height: 250,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFFECEFF2),
          borderRadius: BorderRadius.circular(18),
        ),
        child: _photo == null
            ? const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_a_photo_outlined, color: navy, size: 40),
                  SizedBox(height: 12),
                  Text(
                    'La imagen aparecerá aquí',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 5),
                  Text(
                    'Elige la cámara o una foto de tu galería',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  kIsWeb
                      ? Image.network(_photo!.path, fit: BoxFit.cover)
                      : Image.file(File(_photo!.path), fit: BoxFit.cover),
                  if (_nailDetection != null)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          painter: NailDetectionPainter(_nailDetection!),
                        ),
                      ),
                    ),
                  if (_detectingNail)
                    const Positioned.fill(
                      child: ColoredBox(
                        color: Color(0x66000000),
                        child: Center(
                          child: CircularProgressIndicator(color: Colors.white),
                        ),
                      ),
                    ),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: IconButton.filledTonal(
                      onPressed: _cancelEvaluation,
                      icon: const Icon(Icons.close),
                    ),
                  ),
                ],
              ),
      ),
      if (_detectingNail) ...[
        const SizedBox(height: 8),
        const Text(
          'Detectando automáticamente la uña…',
          style: TextStyle(color: navy, fontWeight: FontWeight.w600),
        ),
      ] else if (_nailDetectionError != null) ...[
        const SizedBox(height: 8),
        Text(
          _nailDetectionError!,
          style: const TextStyle(color: Color(0xFFB42318), fontSize: 12),
        ),
      ] else if (_nailDetection != null) ...[
        const SizedBox(height: 8),
        Text(
          _nailDetection!.detections.isEmpty
              ? 'No se detectó una uña. Intenta tomar otra foto con buena luz y enfoca una sola uña.'
              : 'Uña detectada automáticamente (${_nailDetection!.detections.length}).',
          style: TextStyle(
            color: _nailDetection!.detections.isEmpty
                ? const Color(0xFFB54708)
                : const Color(0xFF087443),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
      const SizedBox(height: 14),
      DropdownButtonFormField<String>(
        initialValue: _selectedNail,
        decoration: const InputDecoration(
          labelText: '¿Qué uña aparece en la foto?',
          border: OutlineInputBorder(),
        ),
        items:
            const [
                  'Mano derecha · pulgar',
                  'Mano derecha · índice',
                  'Mano derecha · medio',
                  'Mano derecha · anular',
                  'Mano derecha · meñique',
                  'Mano izquierda · pulgar',
                  'Mano izquierda · índice',
                  'Mano izquierda · medio',
                  'Mano izquierda · anular',
                  'Mano izquierda · meñique',
                  'Pie derecho · dedo gordo',
                  'Pie izquierdo · dedo gordo',
                  'Otra uña',
                ]
                .map((nail) => DropdownMenuItem(value: nail, child: Text(nail)))
                .toList(),
        onChanged: (nail) {
          if (nail != null) setState(() => _selectedNail = nail);
        },
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _choosePhoto(ImageSource.camera),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Tomar foto'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _choosePhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Galería'),
            ),
          ),
        ],
      ),
      if (_photo != null) ...[
        const SizedBox(height: 12),
        SizedBox(
          height: 48,
          child: FilledButton.icon(
            onPressed: _analyzing ? null : _analyzeWithYolo,
            icon: _analyzing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.psychology_outlined),
            label: Text(
              _analyzing ? 'Analizando con IA…' : 'Analizar con IA',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
            ),
          ),
        ),
      ],
      if (_currentPrediction != null)
        _predictionResultCard(_currentPrediction!),
      const SizedBox(height: 12),
      if (_currentPrediction != null)
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 50,
                child: OutlinedButton.icon(
                  onPressed: _savingScan || _analyzing
                      ? null
                      : _cancelEvaluation,
                  icon: const Icon(Icons.close),
                  label: const Text('Cancelar'),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(child: _saveHistoryButton()),
          ],
        )
      else
        _saveHistoryButton(),
      if (_notice != null) ...[
        const SizedBox(height: 14),
        _noticeBox(_notice!),
      ],
      const SizedBox(height: 20),
      const Text(
        'El análisis de imagen se realiza mediante el modelo YOLOv8 de OnyCare-IA. Esta herramienta es orientativa y no sustituye una consulta médica profesional.',
        style: TextStyle(color: Color(0xFF455365), height: 1.4, fontSize: 12),
      ),
      const SizedBox(height: 16),
      const _MedicalNote(),
    ],
  );

  Widget _saveHistoryButton() => SizedBox(
    height: 50,
    child: FilledButton.icon(
      onPressed: _photo == null || _savingScan || _analyzing
          ? null
          : _saveScanToHistory,
      icon: _savingScan
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : const Icon(Icons.bookmark_add_outlined),
      label: Text(
        _savingScan ? 'Guardando…' : 'Guardar en mi historial',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      style: FilledButton.styleFrom(backgroundColor: navy),
    ),
  );

  Widget _predictionResultCard(YoloPrediction pred) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: pred.color.withValues(alpha: 0.35),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: pred.color.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: pred.badgeBackground,
                  shape: BoxShape.circle,
                ),
                child: Icon(pred.icon, color: pred.color, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pred.labelEs,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: pred.color,
                      ),
                    ),
                    Text(
                      pred.descriptionEs,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF586777),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: pred.badgeBackground,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: pred.color.withValues(alpha: 0.3)),
                ),
                child: Text(
                  '${(pred.confidence * 100).toStringAsFixed(1)}%',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: pred.color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFFE5E7EB)),
          const SizedBox(height: 12),
          const Text(
            'Probabilidades del modelo YOLOv8:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: 8),
          _probabilityRow(
            'Uña sana (healthy)',
            pred.probabilities['healthy'] ?? 0.0,
            const Color(0xFF10B981),
          ),
          const SizedBox(height: 6),
          _probabilityRow(
            'Onicomicosis (hongos)',
            pred.probabilities['onychomycosis'] ?? 0.0,
            const Color(0xFFF59E0B),
          ),
          const SizedBox(height: 6),
          _probabilityRow(
            'Psoriasis ungueal',
            pred.probabilities['psoriasis'] ?? 0.0,
            const Color(0xFF8B5CF6),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final inferenceText =
                  'Tiempo de inferencia: ${pred.inferenceMs.toStringAsFixed(0)} ms';
              const modelText = 'Modelo: YOLOv8-cls (OnyCare)';
              if (constraints.maxWidth < 390) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      inferenceText,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF758391),
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      modelText,
                      style: TextStyle(fontSize: 11, color: Color(0xFF758391)),
                    ),
                  ],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      inferenceText,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF758391),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Flexible(
                    child: Text(
                      modelText,
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 11, color: Color(0xFF758391)),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _probabilityRow(String label, double prob, Color color) {
    final pct = (prob * 100).clamp(0.0, 100.0);
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 12, color: Color(0xFF455365)),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${pct.toStringAsFixed(1)}%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: prob.clamp(0.0, 1.0),
            backgroundColor: const Color(0xFFEAEFF2),
            valueColor: AlwaysStoppedAnimation<Color>(color),
            minHeight: 6,
          ),
        ),
      ],
    );
  }

  CollectionReference<Map<String, dynamic>> _userCollection(String name) {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection(name);
  }

  Future<void> _addObservation() async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => const _ObservationDialog(),
    );
    if (note == null || note.isEmpty) return;
    try {
      await _userCollection('observations')
          .add({'note': note, 'createdAt': FieldValue.serverTimestamp()});
    } catch (error) {
      debugPrint('No se pudo guardar la observación: $error');
      if (mounted) _showMessage('No se pudo guardar la observación.');
    }
  }

  Future<void> _addReminder() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 1)),
      firstDate: now,
      lastDate: DateTime(now.year + 3),
      helpText: '¿Cuándo quieres volver a revisar?',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
      helpText: 'Elige la hora del recordatorio',
    );
    if (time == null || !mounted) return;
    final scheduledAt = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (!scheduledAt.isAfter(DateTime.now())) {
      _showMessage('Elige una fecha y hora futuras.');
      return;
    }

    int? notificationId;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final permissionGranted =
            await _ReminderNotifications.requestPermission();
        if (!permissionGranted) {
          if (mounted) {
            _showMessage('Activa las notificaciones para programar el aviso.');
          }
          return;
        }
        notificationId = DateTime.now().microsecondsSinceEpoch % 2147483647;
        await _ReminderNotifications.schedule(notificationId, scheduledAt);
      }
      await _userCollection('reminders').add({
        'title': 'Recuerda revisar tus uñas',
        'remindAt': Timestamp.fromDate(scheduledAt),
        'notificationId': notificationId,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (mounted) _showMessage('Recordatorio guardado.');
    } catch (error) {
      if (notificationId != null) {
        await _ReminderNotifications.cancel(notificationId);
      }
      debugPrint('No se pudo guardar el recordatorio: $error');
      if (mounted) _showMessage('No se pudo programar el recordatorio.');
    }
  }

  Future<void> _deleteReminder(
    QueryDocumentSnapshot<Map<String, dynamic>> reminder,
  ) async {
    final id = reminder.data()['notificationId'] as int?;
    if (id != null && defaultTargetPlatform == TargetPlatform.android) {
      await _ReminderNotifications.cancel(id);
    }
    await reminder.reference.delete();
  }

  Future<void> _deleteScan(
    QueryDocumentSnapshot<Map<String, dynamic>> scan,
  ) async {
    await scan.reference.delete();
    if (mounted) _showMessage('Foto eliminada de tu historial.');
  }

  Future<void> _deleteAllSavedPhotos() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar fotos guardadas'),
        content: const Text(
          'Se eliminarán de forma permanente todas las fotos de tu historial.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Eliminar fotos'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final photos = await _userCollection('scans').get();
    for (var start = 0; start < photos.docs.length; start += 400) {
      final batch = FirebaseFirestore.instance.batch();
      for (final photo in photos.docs.skip(start).take(400)) {
        batch.delete(photo.reference);
      }
      await batch.commit();
    }
    if (mounted) _showMessage('Se eliminaron las fotos de tu historial.');
  }

  Future<void> _shareScanSummary(
    QueryDocumentSnapshot<Map<String, dynamic>> scan,
  ) async {
    final data = scan.data();
    final timestamp = data['createdAt'] as Timestamp?;
    final date = timestamp == null
        ? 'fecha pendiente'
        : timestamp.toDate().toLocal().toString().split('.').first;
    final diagnosis = data['diagnosis'] as String?;
    final confidence = (data['confidence'] as num?)?.toDouble();

    String analysisDetail =
        'La foto no ha sido analizada por YOLOv8 y no confirma un diagnóstico médico.';
    if (diagnosis != null && data['modelStatus'] == 'analyzed') {
      final confPct = ((confidence ?? 1.0) * 100).toStringAsFixed(1);
      final label = diagnosis == 'healthy'
          ? 'Uña sana'
          : (diagnosis == 'onychomycosis'
                ? 'Onicomicosis (Hongos)'
                : 'Psoriasis ungueal');
      analysisDetail =
          'Diagnóstico IA YOLOv8: $label ($confPct% confianza).\nEvaluación visual orientativa; no sustituye la consulta médica.';
    }

    await SharePlus.instance.share(
      ShareParams(
        text:
            'OnicoScan · Foto de evaluación\n'
            'Uña: ${data['nail'] ?? 'Sin especificar'}\n'
            'Fecha: $date\n'
            '$analysisDetail',
      ),
    );
  }

  Future<void> _showScanComparison(
    Map<String, dynamic> newer,
    Map<String, dynamic> older,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Comparar fotos'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Comparación visual de tus fotos. No representa un diagnóstico.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _comparisonPhoto(newer, 'Más reciente'),
                  const SizedBox(width: 10),
                  _comparisonPhoto(older, 'Anterior'),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Widget _comparisonPhoto(Map<String, dynamic> data, String title) {
    final bytes = _firestoreBytes(data['photoBytes']);
    final timestamp = data['createdAt'] as Timestamp?;
    return Expanded(
      child: Column(
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          if (bytes != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(bytes, height: 140, fit: BoxFit.cover),
            ),
          const SizedBox(height: 6),
          Text(
            timestamp?.toDate().toLocal().toString().split(' ').first ??
                'Fecha pendiente',
            style: const TextStyle(fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _history() {
    final scans = _userCollection('scans')
        .orderBy('createdAt', descending: true)
        .limit(30)
        .snapshots();
    final observations = _userCollection('observations')
        .orderBy('createdAt', descending: true)
        .limit(30)
        .snapshots();
    final reminders = _userCollection('reminders').snapshots();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _addObservation,
                icon: const Icon(Icons.note_add_outlined),
                label: const Text('Añadir observación'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Crear recordatorio',
              onPressed: _addReminder,
              icon: const Icon(Icons.notifications_active_outlined),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Text(
          'Mis fotos de seguimiento',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: scans,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Text('No se pudo cargar el historial.');
            }
            if (!snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final docs = snapshot.data!.docs;
            if (docs.isEmpty) {
              return _emptyCard(
                Icons.history,
                'Aún no hay fotos',
                'Guarda una foto desde Nueva evaluación para empezar.',
              );
            }
            return Column(
              children: [
                for (var index = 0; index < docs.length; index++)
                  _scanCard(docs, index),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        const Text(
          'Recordatorios',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _addReminder,
            icon: const Icon(Icons.add_alarm),
            label: const Text('Programar recordatorio'),
          ),
        ),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: reminders,
          builder: (context, snapshot) {
            if (!snapshot.hasData) return const SizedBox.shrink();
            final docs = snapshot.data!.docs.toList()
              ..sort((a, b) {
                final aDate = (a.data()['remindAt'] as Timestamp).toDate();
                final bDate = (b.data()['remindAt'] as Timestamp).toDate();
                return aDate.compareTo(bDate);
              });
            final now = DateTime.now();
            final upcoming = docs.where((doc) {
              return (doc.data()['remindAt'] as Timestamp).toDate().isAfter(
                now,
              );
            });
            if (upcoming.isEmpty) {
              return const Text(
                'No tienes recordatorios pendientes.',
                style: TextStyle(color: Colors.black54),
              );
            }
            return Column(
              children: upcoming.map((doc) {
                final data = doc.data();
                final date = (data['remindAt'] as Timestamp).toDate().toLocal();
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: Text(data['title'] as String? ?? 'Recordatorio'),
                    subtitle: Text(date.toString().substring(0, 16)),
                    trailing: IconButton(
                      tooltip: 'Eliminar recordatorio',
                      onPressed: () => _deleteReminder(doc),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
        const SizedBox(height: 20),
        const Text(
          'Mi diario de observaciones',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: observations,
          builder: (context, snapshot) {
            if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'Anota cambios o molestias para comentarlos en una consulta.',
                  style: TextStyle(color: Colors.black54),
                ),
              );
            }
            return Column(
              children: snapshot.data!.docs.map((doc) {
                final data = doc.data();
                final timestamp = data['createdAt'] as Timestamp?;
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.edit_note_outlined),
                    title: Text(data['note'] as String? ?? ''),
                    subtitle: Text(
                      timestamp
                              ?.toDate()
                              .toLocal()
                              .toString()
                              .split('.')
                              .first ??
                          'Fecha pendiente',
                    ),
                    trailing: IconButton(
                      tooltip: 'Eliminar observación',
                      onPressed: () => doc.reference.delete(),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
        const SizedBox(height: 14),
        const _MedicalNote(),
      ],
    );
  }

  Widget _scanCard(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    int index,
  ) {
    final scan = docs[index];
    final data = scan.data();
    final bytes = _firestoreBytes(data['photoBytes']);
    final timestamp = data['createdAt'] as Timestamp?;
    final date =
        timestamp?.toDate().toLocal().toString().split('.').first ??
        'Fecha pendiente';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            if (bytes != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(
                  bytes,
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                ),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Builder(
                builder: (_) {
                  final diagnosis = data['diagnosis'] as String?;
                  final confidence = (data['confidence'] as num?)?.toDouble();
                  final modelStatus = data['modelStatus'] as String?;

                  String aiText = 'Foto de seguimiento · sin análisis YOLOv8';
                  Color aiColor = Colors.black54;
                  if (diagnosis != null && modelStatus == 'analyzed') {
                    final confPct = ((confidence ?? 1.0) * 100).toStringAsFixed(
                      0,
                    );
                    switch (diagnosis.toLowerCase()) {
                      case 'healthy':
                        aiText = 'IA: Uña sana ($confPct% confianza)';
                        aiColor = const Color(0xFF10B981);
                        break;
                      case 'onychomycosis':
                        aiText = 'IA: Onicomicosis ($confPct% confianza)';
                        aiColor = const Color(0xFFF59E0B);
                        break;
                      case 'psoriasis':
                        aiText = 'IA: Psoriasis ($confPct% confianza)';
                        aiColor = const Color(0xFF8B5CF6);
                        break;
                    }
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data['nail'] as String? ?? 'Uña sin especificar',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(date, style: const TextStyle(fontSize: 12)),
                      Text(
                        aiText,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: diagnosis != null
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: aiColor,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            PopupMenuButton<String>(
              onSelected: (action) {
                if (action == 'share') _shareScanSummary(scan);
                if (action == 'delete') _deleteScan(scan);
                if (action == 'compare' && index + 1 < docs.length) {
                  _showScanComparison(data, docs[index + 1].data());
                }
              },
              itemBuilder: (_) => [
                if (index + 1 < docs.length)
                  const PopupMenuItem(
                    value: 'compare',
                    child: Text('Comparar con la foto anterior'),
                  ),
                const PopupMenuItem(
                  value: 'share',
                  child: Text('Compartir resumen'),
                ),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Eliminar foto'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _profile() {
    final user = FirebaseAuth.instance.currentUser;
    final name = user?.displayName?.trim().isNotEmpty == true
        ? user!.displayName!.trim()
        : 'Sin nombre';
    final createdAt = user?.metadata.creationTime;
    final providerId = user != null && user.providerData.isNotEmpty
        ? user.providerData.first.providerId
        : null;
    final providerName = providerId == 'google.com'
        ? 'Google'
        : providerId == 'password'
        ? 'Correo y contraseña'
        : 'Cuenta OnicoScan';
    return ListView(
      padding: const EdgeInsets.all(22),
      children: [
        Center(child: _profileAvatar(user)),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                name,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Editar nombre',
              onPressed: _editProfileName,
              icon: const Icon(Icons.edit_outlined, color: navy, size: 20),
            ),
          ],
        ),
        Center(
          child: Text(
            user?.email ?? 'Sin correo',
            style: const TextStyle(color: Colors.black54),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.person_outline, color: navy),
                title: const Text('Nombre'),
                subtitle: Text(name),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.email_outlined, color: navy),
                title: const Text('Correo electrónico'),
                subtitle: Text(user?.email ?? 'Sin correo'),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.login_outlined, color: navy),
                title: const Text('Método de acceso'),
                subtitle: Text(providerName),
              ),
              if (createdAt != null) ...[
                const Divider(height: 1, indent: 56),
                ListTile(
                  leading: const Icon(
                    Icons.calendar_today_outlined,
                    color: navy,
                  ),
                  title: const Text('Cuenta creada'),
                  subtitle: Text(
                    createdAt.toLocal().toString().split(' ').first,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        const _MedicalNote(),
        const SizedBox(height: 8),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined, color: navy),
          title: const Text('Privacidad de mis fotos'),
          subtitle: const Text(
            'Tus fotos se guardan solo cuando tú lo eliges. Puedes borrar una o todas desde aquí o desde el historial.',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _deleteAllSavedPhotos,
        ),
        const SizedBox(height: 14),
        ListTile(
          leading: const Icon(Icons.support_agent_outlined, color: navy),
          title: const Text('Contactar soporte'),
          subtitle: const Text('Envía una consulta o reporta un problema.'),
          onTap: _openSupportRequest,
        ),
        _mySupportRequests(),
        ListTile(
          leading: const Icon(Icons.delete_outline, color: navy),
          title: const Text('Solicitar eliminación de datos'),
          subtitle: const Text('El equipo revisará tu solicitud.'),
          onTap: () => _requestPrivacyAction('delete_account'),
        ),
        ListTile(
          leading: const Icon(Icons.download_outlined, color: navy),
          title: const Text('Solicitar una copia de mis datos'),
          onTap: () => _requestPrivacyAction('export_data'),
        ),
        _adminEntry(),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => FirebaseAuth.instance.signOut(),
          icon: const Icon(Icons.logout),
          label: const Text('Cerrar sesión'),
        ),
      ],
    );
  }

  Widget _profileAvatar(User? user) {
    if (user == null) return _profileAvatarButton(null, null);

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .snapshots(),
      builder: (context, snapshot) {
        final bytes = _firestoreBytes(
          snapshot.data?.data()?['profilePhotoBytes'],
        );
        final ImageProvider? image = bytes != null
            ? MemoryImage(bytes)
            : user.photoURL != null
            ? NetworkImage(user.photoURL!)
            : null;
        return _profileAvatarButton(image, bytes != null);
      },
    );
  }

  Widget _profileAvatarButton(ImageProvider? image, bool? hasPhoto) =>
      Semantics(
        button: true,
        label: hasPhoto == true
            ? 'Cambiar o eliminar foto de perfil'
            : 'Agregar foto de perfil',
        child: InkWell(
          onTap: () => _changeProfilePhoto(hasPhoto: hasPhoto == true),
          customBorder: const CircleBorder(),
          child: Stack(
            children: [
              CircleAvatar(
                radius: 48,
                backgroundColor: const Color(0xFFE4EDF5),
                backgroundImage: image,
                child: image == null
                    ? const Icon(Icons.person_outline, size: 48, color: navy)
                    : null,
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: CircleAvatar(
                  radius: 17,
                  backgroundColor: navy,
                  child: const Icon(
                    Icons.camera_alt,
                    size: 18,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _noticeBox(String text) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF3D9),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, color: Color(0xFF916315), size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              color: Color(0xFF684B12),
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );

  void _showMessage(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
}

class _PublishedContentDetailPage extends StatelessWidget {
  const _PublishedContentDetailPage({required this.data, required this.isTip});

  final Map<String, dynamic> data;
  final bool isTip;

  @override
  Widget build(BuildContext context) {
    final title = data['title'] is String
        ? data['title'] as String
        : (isTip ? 'Consejo de cuidado' : 'Aviso');
    final body = data['body'] is String ? data['body'] as String : '';
    final mediaType = data['mediaType'] as String? ?? 'none';
    final mediaUrl = data['mediaUrl'] as String? ?? '';
    final mediaBytes = _firestoreBytes(data['mediaBytes']);
    final uri = Uri.tryParse(mediaUrl.trim());
    final validUri =
        uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;

    return Scaffold(
      appBar: AppBar(title: Text(isTip ? 'Consejo de cuidado' : 'Aviso')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 32),
        children: [
          Text(
            title,
            style: const TextStyle(
              color: ink,
              fontSize: 24,
              height: 1.2,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (mediaType == 'image' && mediaBytes != null) ...[
            const SizedBox(height: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.memory(
                mediaBytes,
                width: double.infinity,
                fit: BoxFit.fitWidth,
                errorBuilder: (_, _, _) => const _ContentImageError(),
              ),
            ),
          ] else if (mediaType == 'image' && validUri) ...[
            const SizedBox(height: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.network(
                uri.toString(),
                width: double.infinity,
                fit: BoxFit.fitWidth,
                errorBuilder: (_, _, _) => const _ContentImageError(),
              ),
            ),
          ] else if (mediaType == 'video' && validUri) ...[
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () async {
                final opened = await launchUrl(
                  uri,
                  mode: LaunchMode.externalApplication,
                );
                if (!opened && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('No se pudo abrir el video.')),
                  );
                }
              },
              icon: const Icon(Icons.play_circle_outline),
              label: const Text('Ver video'),
            ),
          ],
          const SizedBox(height: 18),
          Text(
            body,
            style: const TextStyle(
              color: Color(0xFF38534D),
              fontSize: 16,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 22),
          const _MedicalNote(),
        ],
      ),
    );
  }
}

class _ContentImageError extends StatelessWidget {
  const _ContentImageError();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    color: const Color(0xFFF0F2F4),
    child: const Text(
      'No se pudo mostrar esta imagen.',
      textAlign: TextAlign.center,
      style: TextStyle(color: Colors.black54),
    ),
  );
}

class _MedicalNote extends StatelessWidget {
  const _MedicalNote();
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(15),
    decoration: BoxDecoration(
      color: const Color(0xFFEAF2EF),
      borderRadius: BorderRadius.circular(14),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.medical_information_outlined, color: Color(0xFF176B62)),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            'La app ofrece información orientativa. Una foto no confirma una infección; consulta con un profesional de salud.',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: Color(0xFF38534D),
            ),
          ),
        ),
      ],
    ),
  );
}

class _EditNameDialog extends StatefulWidget {
  const _EditNameDialog({required this.initialName});

  final String initialName;

  @override
  State<_EditNameDialog> createState() => _EditNameDialogState();
}

class _EditNameDialogState extends State<_EditNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Editar nombre'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      textCapitalization: TextCapitalization.words,
      decoration: const InputDecoration(labelText: 'Nombre completo'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('Guardar'),
      ),
    ],
  );
}

class _ObservationDialog extends StatefulWidget {
  const _ObservationDialog();

  @override
  State<_ObservationDialog> createState() => _ObservationDialogState();
}

class _ObservationDialogState extends State<_ObservationDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Añadir observación'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      minLines: 3,
      maxLines: 5,
      maxLength: 500,
      decoration: const InputDecoration(
        hintText: 'Anota cambios o molestias que quieras recordar.',
        border: OutlineInputBorder(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text.trim()),
        child: const Text('Guardar'),
      ),
    ],
  );
}

class _ReminderNotifications {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  static Future<void> initialize() async {
    tz_data.initializeTimeZones();
    final localTimeZone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(localTimeZone.identifier));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    _initialized = true;
  }

  static Future<bool> requestPermission() async {
    if (!_initialized) return false;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.requestNotificationsPermission() ?? true;
  }

  static Future<void> schedule(int id, DateTime date) async {
    await _plugin.zonedSchedule(
      id: id,
      title: 'OnicoScan',
      body: 'Es momento de revisar tus uñas o anotar cómo te sientes.',
      scheduledDate: tz.TZDateTime.from(date, tz.local),
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'onic_scan_reminders',
          'Recordatorios de OnicoScan',
          channelDescription: 'Avisos opcionales de seguimiento personal.',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    );
  }

  static Future<void> cancel(int id) => _plugin.cancel(id: id);
}

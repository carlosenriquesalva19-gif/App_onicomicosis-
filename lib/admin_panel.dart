import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image_lib;
import 'package:image_picker/image_picker.dart';

const _adminNavy = Color(0xFF064B91);
const _adminInk = Color(0xFF172536);

Uint8List? _asUint8List(dynamic value) {
  if (value == null) return null;
  if (value is Uint8List) return value;
  if (value is List) {
    try {
      return Uint8List.fromList(
        value.map((byte) {
          if (byte is! num) throw const FormatException('Invalid image byte');
          return byte.toInt();
        }).toList(growable: false),
      );
    } on FormatException {
      return null;
    }
  }
  return null;
}

class AdminPanel extends StatelessWidget {
  const AdminPanel({super.key});

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 5,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Administración'),
        actions: [
          IconButton(
            tooltip: 'Cerrar sesión',
            onPressed: () => FirebaseAuth.instance.signOut(),
            icon: const Icon(Icons.logout),
          ),
          const SizedBox(width: 8),
        ],
        bottom: const TabBar(
          isScrollable: true,
          tabs: [
            Tab(icon: Icon(Icons.dashboard_outlined), text: 'Resumen'),
            Tab(icon: Icon(Icons.people_outline), text: 'Cuentas'),
            Tab(icon: Icon(Icons.campaign_outlined), text: 'Contenido'),
            Tab(icon: Icon(Icons.support_agent_outlined), text: 'Solicitudes'),
            Tab(icon: Icon(Icons.history), text: 'Actividad'),
          ],
        ),
      ),
      body: const TabBarView(
        children: [
          _OverviewTab(),
          _AccountsTab(),
          _ContentTab(),
          _RequestsTab(),
          _ActivityTab(),
        ],
      ),
    ),
  );
}

class _OverviewTab extends StatelessWidget {
  const _OverviewTab();

  Future<List<int>> _loadCounts() async {
    final db = FirebaseFirestore.instance;
    final counts = await Future.wait([
      db.collection('users').count().get(),
      db.collection('app_events').count().get(),
      db.collection('app_errors').count().get(),
      db
          .collection('support_requests')
          .where('status', isEqualTo: 'open')
          .count()
          .get(),
      db
          .collection('privacy_requests')
          .where('status', isEqualTo: 'pending')
          .count()
          .get(),
    ]);
    return counts.map((snapshot) => snapshot.count ?? 0).toList();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<int>>(
    future: _loadCounts(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _AdminMessage(
          icon: Icons.cloud_off_outlined,
          title: 'No se pudieron cargar las métricas',
          detail: 'Verifica que Firestore esté creado y que las reglas estén publicadas.',
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final counts = snapshot.data!;
      return ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: const LinearGradient(
                colors: [_adminNavy, Color(0xFF2878C8)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Panel de control',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Resumen general de OnicoScan',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'COMUNIDAD Y USO',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 760
                  ? 3
                  : constraints.maxWidth >= 480
                  ? 2
                  : 1;
              final width =
                  (constraints.maxWidth - (columns - 1) * 12) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _MetricCard(
                    width: width,
                    icon: Icons.people_outline,
                    label: 'Cuentas registradas',
                    value: counts[0],
                  ),
                  _MetricCard(
                    width: width,
                    icon: Icons.open_in_new,
                    label: 'Aperturas registradas',
                    value: counts[1],
                  ),
                  _MetricCard(
                    width: width,
                    icon: Icons.error_outline,
                    label: 'Errores reportados',
                    value: counts[2],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          const Text(
            'PENDIENTES DE ATENCIÓN',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 520 ? 2 : 1;
              final width =
                  (constraints.maxWidth - (columns - 1) * 12) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _MetricCard(
                    width: width,
                    icon: Icons.support_agent_outlined,
                    label: 'Soporte pendiente',
                    value: counts[3],
                  ),
                  _MetricCard(
                    width: width,
                    icon: Icons.privacy_tip_outlined,
                    label: 'Privacidad pendiente',
                    value: counts[4],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),
          const _AdminInfoCard(
            text: 'Los errores aquí son los que la app alcanza a reportar; no representan todos los cierres inesperados. Las métricas de YOLOv8 se añadirán cuando el modelo esté integrado.',
          ),
        ],
      );
    },
  );
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.width,
    required this.icon,
    required this.label,
    required this.value,
  });
  final double width;
  final IconData icon;
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: Card(
      elevation: 1,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE7EBF0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF1F7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(icon, color: _adminNavy),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$value',
                    style: const TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                      color: _adminInk,
                    ),
                  ),
                  Text(
                    label,
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _AccountsTab extends StatelessWidget {
  const _AccountsTab();

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection('users')
        .orderBy('createdAt', descending: true)
        .limit(100)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _AdminMessage(
          icon: Icons.lock_outline,
          title: 'No se pudieron cargar las cuentas',
          detail: 'Comprueba los permisos de administrador en Firestore.',
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.data!.docs.isEmpty) {
        return const _AdminMessage(
          icon: Icons.people_outline,
          title: 'Todavía no hay cuentas',
          detail: 'Las cuentas aparecerán cuando los usuarios inicien sesión.',
        );
      }
      return ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: snapshot.data!.docs.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final doc = snapshot.data!.docs[index];
          final user = doc.data();
          final status = user['status'] as String? ?? 'active';
          final suspended = status == 'suspended';
          return Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: suspended
                    ? Colors.orange.shade100
                    : const Color(0xFFE4EFFA),
                child: Icon(
                  suspended ? Icons.pause_circle_outline : Icons.person_outline,
                  color: _adminNavy,
                ),
              ),
              title: Text(
                (user['name'] as String?)?.isNotEmpty == true
                    ? user['name'] as String
                    : 'Sin nombre',
              ),
              subtitle: Text(
                '${user['email'] ?? 'Sin correo'}\n${suspended ? 'Suspendida en OnicoScan' : 'Activa'}',
                maxLines: 2,
              ),
              isThreeLine: true,
              trailing: PopupMenuButton<String>(
                tooltip: 'Gestionar cuenta',
                onSelected: (value) =>
                    _setAccountStatus(context, doc.id, value),
                itemBuilder: (_) => [
                  if (!suspended)
                    const PopupMenuItem(
                      value: 'suspended',
                      child: Text('Suspender acceso'),
                    ),
                  if (suspended)
                    const PopupMenuItem(
                      value: 'active',
                      child: Text('Reactivar acceso'),
                    ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

Future<void> _setAccountStatus(
  BuildContext context,
  String uid,
  String status,
) async {
  try {
    await FirebaseFirestore.instance.collection('users').doc(uid).update({
      'status': status,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await _writeAdminLog('account_$status', uid, 'status=$status');
    if (context.mounted) {
      _showSnack(
        context,
        status == 'active'
            ? 'Acceso reactivado.'
            : 'Acceso suspendido en OnicoScan.',
      );
    }
  } catch (_) {
    if (context.mounted) {
      _showSnack(context, 'No se pudo actualizar la cuenta.');
    }
  }
}

class _ContentTab extends StatelessWidget {
  const _ContentTab();

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      const Text(
        'Publica consejos y avisos visibles para los usuarios.',
        style: TextStyle(color: Colors.black54, height: 1.4),
      ),
      const SizedBox(height: 14),
      _ContentCollection(
        title: 'Consejos de cuidado',
        collection: 'care_tips',
        icon: Icons.health_and_safety_outlined,
      ),
      const SizedBox(height: 16),
      _ContentCollection(
        title: 'Avisos',
        collection: 'announcements',
        icon: Icons.campaign_outlined,
      ),
    ],
  );
}

class _ContentCollection extends StatelessWidget {
  const _ContentCollection({
    required this.title,
    required this.collection,
    required this.icon,
  });
  final String title;
  final String collection;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: _adminNavy),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: _adminInk,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => _editContent(context, collection),
                icon: const Icon(Icons.add_circle_outline),
                tooltip: 'Agregar',
              ),
            ],
          ),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection(collection)
                .orderBy('updatedAt', descending: true)
                .limit(30)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('No se pudo cargar el contenido.'),
                );
              }
              if (!snapshot.hasData) {
                return const LinearProgressIndicator();
              }
              if (snapshot.data!.docs.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    'Aún no hay publicaciones.',
                    style: TextStyle(color: Colors.black54),
                  ),
                );
              }
              return Column(
                children: snapshot.data!.docs.map((doc) {
                  final data = doc.data();
                  final published = data['published'] == true;
                  final mediaUrl = data['mediaUrl'] as String? ?? '';
                  final mediaType = data['mediaType'] as String? ?? 'none';
                  final mediaBytes = _asUint8List(data['mediaBytes']);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: mediaType == 'image' && mediaBytes != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              mediaBytes,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          )
                        : mediaType == 'image' && mediaUrl.isNotEmpty
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.network(
                              mediaUrl,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.broken_image_outlined,
                                color: _adminNavy,
                              ),
                            ),
                          )
                        : Icon(
                            mediaType == 'video'
                                ? Icons.play_circle_outline
                                : icon,
                            color: _adminNavy,
                          ),
                    title: Text(data['title'] as String? ?? 'Sin título'),
                    subtitle: Text(
                      '${published ? 'Publicado' : 'Borrador'}${mediaType == 'image'
                          ? ' · Foto'
                          : mediaType == 'video'
                          ? ' · Video'
                          : ''} · ${data['body'] ?? ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () =>
                        _editContent(context, collection, document: doc),
                    trailing: IconButton(
                      onPressed: () => _deleteContent(context, collection, doc),
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Eliminar',
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    ),
  );
}

Future<void> _editContent(
  BuildContext context,
  String collection, {
  DocumentSnapshot<Map<String, dynamic>>? document,
}) async {
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (_) =>
          _ContentEditorPage(collection: collection, document: document),
    ),
  );
}

class _ContentEditorPage extends StatefulWidget {
  const _ContentEditorPage({required this.collection, this.document});

  final String collection;
  final DocumentSnapshot<Map<String, dynamic>>? document;

  @override
  State<_ContentEditorPage> createState() => _ContentEditorPageState();
}

class _ContentEditorPageState extends State<_ContentEditorPage> {
  late final TextEditingController _title;
  late final TextEditingController _body;
  late final TextEditingController _mediaUrl;
  Uint8List? _mediaBytes;
  late bool _published;
  late String _mediaType;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final data = widget.document?.data() ?? {};
    _title = TextEditingController(text: data['title'] as String? ?? '');
    _body = TextEditingController(text: data['body'] as String? ?? '');
    _mediaUrl = TextEditingController(text: data['mediaUrl'] as String? ?? '');
    _mediaBytes = _asUint8List(data['mediaBytes']);
    _published = data['published'] as bool? ?? true;
    _mediaType = data['mediaType'] as String? ?? 'none';
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _mediaUrl.dispose();
    super.dispose();
  }

  Future<void> _chooseImage() async {
    final bytes = await _pickContentImage(context);
    if (!mounted || bytes == null) return;
    setState(() {
      _mediaType = 'image';
      _mediaBytes = bytes;
      _mediaUrl.clear();
    });
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _body.text.trim().isEmpty) {
      _showSnack(context, 'Escribe el título y el contenido.');
      return;
    }
    if (!_validMediaLink(
      _mediaUrl.text,
      _mediaType,
      hasImage: _mediaBytes != null,
    )) {
      _showSnack(context, 'Revisa el enlace o selecciona una foto.');
      return;
    }

    setState(() => _saving = true);
    try {
      final ref = FirebaseFirestore.instance.collection(widget.collection);
      final fields = <String, dynamic>{
        'title': _title.text.trim(),
        'body': _body.text.trim(),
        'mediaUrl': _mediaUrl.text.trim(),
        'mediaType': _mediaType,
        'published': _published,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (_mediaType == 'image' && _mediaBytes != null) {
        fields['mediaBytes'] = _mediaBytes!;
        fields['mediaUrl'] = '';
      } else if (widget.document != null) {
        fields['mediaBytes'] = FieldValue.delete();
      }
      if (widget.document == null) {
        await ref.add({...fields, 'createdAt': FieldValue.serverTimestamp()});
      } else {
        await ref.doc(widget.document!.id).update(fields);
      }
      await _writeAdminLog(
        widget.document == null ? 'content_create' : 'content_update',
        widget.document?.id ?? widget.collection,
        widget.collection,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        _showSnack(context, 'No se pudo guardar. Comprueba tu conexión.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    backgroundColor: Colors.white,
    appBar: AppBar(
      backgroundColor: _adminNavy,
      foregroundColor: Colors.white,
      title: Text(
        widget.document == null ? 'Nueva publicación' : 'Editar publicación',
      ),
      leading: IconButton(
        tooltip: 'Cerrar',
        onPressed: _saving ? null : () => Navigator.of(context).pop(),
        icon: const Icon(Icons.close),
      ),
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Completa la publicación. Los campos con * son necesarios.',
                    style: TextStyle(color: Colors.black54, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Contenido',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _title,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Título *',
                      hintText: 'Escribe un título claro',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.title),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _body,
                    minLines: 4,
                    maxLines: 8,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Consejo o descripción *',
                      hintText: 'Escribe aquí el consejo o aviso completo.',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Foto o video (opcional)',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Agrega una imagen desde tu galería o pega un enlace de video.',
                    style: TextStyle(color: Colors.black54, height: 1.4),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _saving ? null : _chooseImage,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Elegir foto'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _mediaType = 'video';
                                _mediaBytes = null;
                                _mediaUrl.clear();
                              }),
                        icon: const Icon(Icons.video_library_outlined),
                        label: const Text('Agregar video'),
                      ),
                      if (_mediaType != 'none')
                        TextButton.icon(
                          onPressed: _saving
                              ? null
                              : () => setState(() {
                                  _mediaType = 'none';
                                  _mediaBytes = null;
                                  _mediaUrl.clear();
                                }),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Quitar multimedia'),
                        ),
                    ],
                  ),
                  if (_mediaType == 'video') ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _mediaUrl,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Enlace del video *',
                        hintText: 'https://…',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.link),
                        helperText: 'Pega un enlace público de YouTube.',
                      ),
                    ),
                  ],
                  if (_mediaType == 'image') ...[
                    const SizedBox(height: 12),
                    if (_mediaBytes != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(
                          _mediaBytes!,
                          height: 220,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                      )
                    else
                      TextField(
                        controller: _mediaUrl,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: 'O pega el enlace de una foto *',
                          hintText: 'https://…',
                          border: OutlineInputBorder(),
                          prefixIcon: Icon(Icons.link),
                        ),
                      ),
                  ],
                  const SizedBox(height: 24),
                  const Text(
                    'Visibilidad',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _published ? 'Publicar ahora' : 'Guardar borrador',
                    ),
                    subtitle: Text(
                      _published
                          ? 'Visible para los usuarios.'
                          : 'Solo visible en el panel de administración.',
                    ),
                    value: _published,
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _published = value),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE7EBF0))),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: const Text('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.publish_outlined),
                      label: Text(_saving ? 'Guardando…' : 'Guardar'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

bool _validMediaLink(String value, String type, {required bool hasImage}) {
  if (type == 'none') return value.trim().isEmpty && !hasImage;
  if (type == 'image' && hasImage) return true;
  if (value.trim().isEmpty) return false;
  final uri = Uri.tryParse(value.trim());
  return (type == 'image' || type == 'video') &&
      uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty;
}

Future<Uint8List?> _pickContentImage(BuildContext context) async {
  try {
    final photo = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      imageQuality: 82,
    );
    if (photo == null) return null;
    final decoded = image_lib.decodeImage(await photo.readAsBytes());
    if (decoded == null) throw const FormatException('Imagen no válida');
    final resized = decoded.width > 1200
        ? image_lib.copyResize(decoded, width: 1200)
        : decoded;
    for (final quality in [75, 65, 55, 45]) {
      final compressed = Uint8List.fromList(
        image_lib.encodeJpg(resized, quality: quality),
      );
      if (compressed.lengthInBytes <= 716800) return compressed;
    }
    throw const FormatException('La imagen supera el tamaño permitido');
  } catch (_) {
    if (context.mounted) {
      _showSnack(context, 'No se pudo seleccionar o comprimir la foto.');
    }
    return null;
  }
}

Future<void> _deleteContent(
  BuildContext context,
  String collection,
  DocumentSnapshot<Map<String, dynamic>> document,
) async {
  final confirm = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Eliminar publicación'),
      content: const Text('Esta publicación dejará de aparecer en la app.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (confirm != true) {
    return;
  }
  await FirebaseFirestore.instance
      .collection(collection)
      .doc(document.id)
      .delete();
  await _writeAdminLog('content_delete', document.id, collection);
}

class _RequestsTab extends StatelessWidget {
  const _RequestsTab();

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      const Text(
        'Soporte',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: _adminInk,
        ),
      ),
      _RequestList(collection: 'support_requests', privacy: false),
      const SizedBox(height: 18),
      const Text(
        'Privacidad',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: _adminInk,
        ),
      ),
      const SizedBox(height: 5),
      const Text(
        'Marcar una solicitud como atendida no borra automáticamente los datos; la eliminación debe completarse por el procedimiento configurado.',
        style: TextStyle(fontSize: 12, color: Colors.black54, height: 1.4),
      ),
      _RequestList(collection: 'privacy_requests', privacy: true),
    ],
  );
}

class _RequestList extends StatelessWidget {
  const _RequestList({required this.collection, required this.privacy});
  final String collection;
  final bool privacy;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection(collection)
        .orderBy('createdAt', descending: true)
        .limit(50)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Padding(
          padding: EdgeInsets.all(12),
          child: Text('No se pudieron cargar las solicitudes.'),
        );
      }
      if (!snapshot.hasData) {
        return const LinearProgressIndicator();
      }
      if (snapshot.data!.docs.isEmpty) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Text(
            'No hay solicitudes.',
            style: TextStyle(color: Colors.black54),
          ),
        );
      }
      return Column(
        children: snapshot.data!.docs.map((doc) {
          final data = doc.data();
          final status = data['status'] as String? ?? 'pending';
          return Card(
            child: ListTile(
              leading: Icon(
                privacy
                    ? Icons.privacy_tip_outlined
                    : Icons.support_agent_outlined,
                color: _adminNavy,
              ),
              title: Text(
                privacy
                    ? _privacyLabel(data['type'] as String?)
                    : 'Solicitud de soporte',
              ),
              subtitle: Text(
                '${data['email'] ?? data['userId'] ?? ''}\n${privacy ? status : (data['message'] ?? '')}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: true,
              trailing: PopupMenuButton<String>(
                tooltip: 'Cambiar estado',
                onSelected: (value) =>
                    _updateRequest(context, collection, doc, value),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'in_progress',
                    child: Text('En revisión'),
                  ),
                  const PopupMenuItem(
                    value: 'completed',
                    child: Text('Marcar atendida'),
                  ),
                ],
              ),
              onTap: privacy ? null : () => _replyToSupport(context, doc),
            ),
          );
        }).toList(),
      );
    },
  );
}

String _privacyLabel(String? type) => switch (type) {
  'delete_account' => 'Solicitud de eliminación',
  'export_data' => 'Solicitud de exportación',
  _ => 'Solicitud de privacidad',
};

Future<void> _updateRequest(
  BuildContext context,
  String collection,
  DocumentSnapshot<Map<String, dynamic>> document,
  String status,
) async {
  await FirebaseFirestore.instance
      .collection(collection)
      .doc(document.id)
      .update({
        'status': status,
        'reviewedAt': FieldValue.serverTimestamp(),
        'reviewedBy': FirebaseAuth.instance.currentUser?.uid,
      });
  await _writeAdminLog('request_$status', document.id, collection);
  if (context.mounted) {
    _showSnack(context, 'Estado actualizado.');
  }
}

Future<void> _replyToSupport(
  BuildContext context,
  DocumentSnapshot<Map<String, dynamic>> document,
) async {
  final response = TextEditingController(
    text: document.data()?['response'] as String? ?? '',
  );
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Responder soporte'),
      content: TextField(
        controller: response,
        minLines: 2,
        maxLines: 5,
        decoration: const InputDecoration(labelText: 'Respuesta'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Guardar respuesta'),
        ),
      ],
    ),
  );
  if (result == true) {
    await FirebaseFirestore.instance
        .collection('support_requests')
        .doc(document.id)
        .update({
          'response': response.text.trim(),
          'status': 'completed',
          'reviewedAt': FieldValue.serverTimestamp(),
          'reviewedBy': FirebaseAuth.instance.currentUser?.uid,
        });
    await _writeAdminLog('support_reply', document.id, 'response saved');
  }
  response.dispose();
}

class _ActivityTab extends StatelessWidget {
  const _ActivityTab();

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      const Text(
        'Errores reportados',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: _adminInk,
        ),
      ),
      _ActivityList(
        collection: 'app_errors',
        emptyText: 'No hay errores reportados.',
      ),
      const SizedBox(height: 18),
      const Text(
        'Acciones administrativas',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: _adminInk,
        ),
      ),
      _ActivityList(
        collection: 'admin_logs',
        emptyText: 'Aún no hay acciones registradas.',
      ),
    ],
  );
}

class _ActivityList extends StatelessWidget {
  const _ActivityList({required this.collection, required this.emptyText});
  final String collection;
  final String emptyText;

  @override
  Widget build(
    BuildContext context,
  ) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
    stream: FirebaseFirestore.instance
        .collection(collection)
        .orderBy('createdAt', descending: true)
        .limit(30)
        .snapshots(),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Padding(
          padding: EdgeInsets.all(10),
          child: Text('No se pudo cargar el registro.'),
        );
      }
      if (!snapshot.hasData) {
        return const LinearProgressIndicator();
      }
      if (snapshot.data!.docs.isEmpty) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(emptyText, style: const TextStyle(color: Colors.black54)),
        );
      }
      return Column(
        children: snapshot.data!.docs.map((doc) {
          final data = doc.data();
          return ListTile(
            dense: true,
            leading: Icon(
              collection == 'app_errors' ? Icons.error_outline : Icons.history,
              color: collection == 'app_errors'
                  ? Colors.deepOrange
                  : _adminNavy,
            ),
            title: Text(
              (data['action'] ?? data['message'] ?? 'Actividad').toString(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${data['actorEmail'] ?? data['userId'] ?? ''} · ${_formatDate(data['createdAt'])}',
            ),
          );
        }).toList(),
      );
    },
  );
}

Future<void> _writeAdminLog(
  String action,
  String targetId,
  String details,
) async {
  final user = FirebaseAuth.instance.currentUser;
  await FirebaseFirestore.instance.collection('admin_logs').add({
    'actorUid': user?.uid,
    'actorEmail': user?.email,
    'action': action,
    'targetId': targetId,
    'details': details,
    'createdAt': FieldValue.serverTimestamp(),
  });
}

String _formatDate(dynamic value) {
  if (value is! Timestamp) {
    return 'fecha pendiente';
  }
  final date = value.toDate().toLocal();
  final day = date.day.toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  return '$day/$month/${date.year}';
}

class _AdminMessage extends StatelessWidget {
  const _AdminMessage({
    required this.icon,
    required this.title,
    required this.detail,
  });
  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: _adminNavy, size: 42),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 7),
          Text(
            detail,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54, height: 1.4),
          ),
        ],
      ),
    ),
  );
}

class _AdminInfoCard extends StatelessWidget {
  const _AdminInfoCard({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Card(
    color: const Color(0xFFEAF1F7),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          height: 1.45,
          color: Color(0xFF344C63),
        ),
      ),
    ),
  );
}

void _showSnack(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

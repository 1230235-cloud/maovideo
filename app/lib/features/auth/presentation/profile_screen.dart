import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../updates/data/update_service.dart';
import '../../updates/presentation/update_dialog.dart';
import '../data/auth_repository.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _nameController = TextEditingController();
  bool _initialized = false;
  bool _saving = false;
  bool _checkingUpdates = false;
  String? _appVersion;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    final version = await ref.read(updateServiceProvider).getCurrentVersion();
    if (mounted) setState(() => _appVersion = version);
  }

  Future<void> _checkUpdatesManually() async {
    setState(() => _checkingUpdates = true);
    try {
      final service = ref.read(updateServiceProvider);
      final update = await service.checkForUpdates();
      if (!mounted) return;
      if (update != null) {
        await showUpdateAvailableDialog(
          context,
          updateInfo: update,
          updateService: service,
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Ya tienes la última versión instalada.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo verificar actualizaciones: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    final repo = ref.read(authRepositoryProvider);
    if (repo == null || _nameController.text.trim().isEmpty) return;

    setState(() => _saving = true);
    try {
      await repo.updateDisplayName(_nameController.text);
      ref.invalidate(currentProfileProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nombre de perfil actualizado.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(currentProfileProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Perfil')),
      body: profileAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error al cargar el perfil: $e')),
        data: (profile) {
          if (profile == null) {
            return const Center(child: Text('No hay sesión activa.'));
          }

          if (!_initialized) {
            _nameController.text = profile.displayName;
            _initialized = true;
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: AppTheme.accent,
                        child: Text(
                          (profile.displayName.isNotEmpty
                                  ? profile.displayName[0]
                                  : 'U')
                              .toUpperCase(),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              profile.displayName.isEmpty
                                  ? 'Usuario'
                                  : profile.displayName,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              profile.email,
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Chip(
                              label: Text(
                                profile.isAdmin ? 'Administrador' : 'Usuario',
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),
                  TextField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: 'Nombre visible',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _saving ? null : _saveName,
                    child: const Text('Guardar cambios'),
                  ),
                  if (profile.isAdmin) ...[
                    const Divider(height: 40),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.admin_panel_settings_outlined,
                        color: AppTheme.accent,
                      ),
                      title: const Text('Panel de Administración'),
                      subtitle: const Text(
                        'Sincronizar Google Drive, corregir TMDB y gestionar usuarios',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/admin'),
                    ),
                  ],
                  const Divider(height: 40),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.system_update_outlined),
                    title: const Text('Buscar actualizaciones'),
                    subtitle: Text(
                      _appVersion != null
                          ? 'Versión actual: v$_appVersion (GitHub Releases)'
                          : 'Comprobar nuevas versiones en GitHub',
                    ),
                    trailing: _checkingUpdates
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: _checkingUpdates ? null : _checkUpdatesManually,
                  ),
                  const Divider(height: 32),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await ref.read(authRepositoryProvider)?.signOut();
                    },
                    icon: const Icon(Icons.logout),
                    label: const Text('Cerrar sesión'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/user_profile.dart';
import '../../catalog/data/catalog_repository.dart';
import '../../catalog/domain/media_models.dart';

class AdminScreen extends ConsumerStatefulWidget {
  const AdminScreen({super.key});

  @override
  ConsumerState<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends ConsumerState<AdminScreen> {
  bool _syncing = false;
  String? _syncResult;
  List<UserProfile> _users = const [];
  bool _loadingUsers = true;

  @override
  void initState() {
    super.initState();
    _loadUsers();
  }

  Future<void> _loadUsers() async {
    final repo = ref.read(authRepositoryProvider);
    if (repo == null) return;
    setState(() => _loadingUsers = true);
    try {
      final users = await repo.fetchAllProfiles();
      if (mounted) setState(() => _users = users);
    } finally {
      if (mounted) setState(() => _loadingUsers = false);
    }
  }

  Future<void> _runDriveSync() async {
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return;

    setState(() {
      _syncing = true;
      _syncResult = null;
    });

    try {
      final data = await repo.triggerDriveSync();
      final summary = (data['summary'] as Map<String, dynamic>?) ?? {};
      final movies = summary['moviesSynced'] ?? 0;
      final series = summary['seriesSynced'] ?? 0;
      final animes = summary['animesSynced'] ?? 0;
      final episodes = summary['episodesSynced'] ?? 0;

      ref.invalidate(catalogListProvider);
      if (mounted) {
        setState(() {
          _syncResult =
              'Sincronización completada: $movies películas, $series series, $animes animes y $episodes episodios procesados.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _syncResult = 'Error al sincronizar: $e');
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _openTmdbRemapDialog(MediaItem item) async {
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return;

    final queryController = TextEditingController(text: item.title);
    var results = <TmdbSearchResult>[];
    var searching = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> search() async {
              setDialogState(() => searching = true);
              try {
                final found = await repo.searchTmdb(
                  query: queryController.text.trim(),
                  type: item.type,
                );
                setDialogState(() => results = found);
              } finally {
                setDialogState(() => searching = false);
              }
            }

            return AlertDialog(
              backgroundColor: AppTheme.surface,
              title: Text('Corregir ficha TMDB: ${item.title}'),
              content: SizedBox(
                width: 460,
                height: 360,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: queryController,
                            decoration: const InputDecoration(
                              hintText: 'Buscar título en TMDB...',
                            ),
                            onSubmitted: (_) => search(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: searching ? null : search,
                          child: const Text('Buscar'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: searching
                          ? const Center(child: CircularProgressIndicator())
                          : ListView.builder(
                              itemCount: results.length,
                              itemBuilder: (_, index) {
                                final r = results[index];
                                return ListTile(
                                  title: Text(
                                    '${r.title}${r.year != null ? ' (${r.year})' : ''}',
                                  ),
                                  subtitle: Text(
                                    r.overview,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () async {
                                    await repo.remapTmdb(
                                      mediaItemId: item.id,
                                      tmdbId: r.tmdbId,
                                      type: item.type,
                                    );
                                    ref.invalidate(catalogListProvider);
                                    if (ctx.mounted) Navigator.of(ctx).pop();
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cerrar'),
                ),
              ],
            );
          },
        );
      },
    );

    queryController.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalogAsync = ref.watch(catalogListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Panel de Administración')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Sincronización con Google Drive y TMDB',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Escanea las carpetas /Peliculas, /Series y /Animes de tu Google Drive y actualiza carátulas, sinopsis y episodios automáticamente.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _syncing ? null : _runDriveSync,
                    icon: _syncing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.sync),
                    label: Text(
                      _syncing
                          ? 'Sincronizando...'
                          : 'Sincronizar Google Drive ahora',
                    ),
                  ),
                  if (_syncResult != null) ...[
                    const SizedBox(height: 12),
                    Text(_syncResult!),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Gestión de Usuarios',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          if (_loadingUsers)
            const Center(child: CircularProgressIndicator())
          else
            Card(
              child: Column(
                children: [
                  for (final user in _users)
                    SwitchListTile(
                      title: Text(
                        user.displayName.isEmpty ? user.email : user.displayName,
                      ),
                      subtitle: Text(
                        '${user.email} · ${user.isAdmin ? 'Administrador' : 'Usuario'}',
                      ),
                      value: user.isActive,
                      onChanged: user.isAdmin
                          ? null
                          : (value) async {
                              await ref
                                  .read(authRepositoryProvider)
                                  ?.setUserActiveStatus(
                                    userId: user.id,
                                    isActive: value,
                                  );
                              await _loadUsers();
                            },
                    ),
                ],
              ),
            ),
          const SizedBox(height: 24),
          const Text(
            'Corregir Metadatos de TMDB',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          catalogAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('Error: $e'),
            data: (items) => Card(
              child: Column(
                children: [
                  for (final item in items)
                    ListTile(
                      title: Text(item.title),
                      subtitle: Text(
                        '${item.typeLabel} · TMDB ID: ${item.tmdbId ?? 'Sin asignar'}',
                      ),
                      trailing: TextButton(
                        onPressed: () => _openTmdbRemapDialog(item),
                        child: const Text('Corregir'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

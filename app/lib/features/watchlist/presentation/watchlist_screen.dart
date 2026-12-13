import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../catalog/data/catalog_repository.dart';
import '../../catalog/presentation/widgets/poster_card.dart';

class WatchlistScreen extends ConsumerWidget {
  const WatchlistScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalogAsync = ref.watch(catalogListProvider);
    final watchlistIdsAsync = ref.watch(watchlistIdsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Mi Lista')),
      body: catalogAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error al cargar Mi Lista: $e')),
        data: (items) {
          final savedIds = watchlistIdsAsync.valueOrNull ?? const <String>{};
          final savedItems =
              items.where((item) => savedIds.contains(item.id)).toList();

          if (savedItems.isEmpty) {
            return const Center(
              child: Text(
                'Aún no has guardado películas ni series en Mi Lista.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            );
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              final crossAxisCount =
                  (constraints.maxWidth / 160).floor().clamp(2, 7);
              return GridView.builder(
                padding: const EdgeInsets.all(16),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  childAspectRatio: 0.56,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 16,
                ),
                itemCount: savedItems.length,
                itemBuilder: (context, index) {
                  final item = savedItems[index];
                  return PosterCard(
                    item: item,
                    width: double.infinity,
                    onTap: () => context.push('/media/${item.id}'),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

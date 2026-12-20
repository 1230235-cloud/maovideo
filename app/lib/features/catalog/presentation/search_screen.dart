import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../data/catalog_repository.dart';
import 'widgets/poster_card.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  String _query = '';
  String _typeFilter = 'all'; // all | movie | series
  String? _selectedGenre;

  @override
  Widget build(BuildContext context) {
    final catalogAsync = ref.watch(catalogListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Explorar')),
      body: catalogAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error al cargar el catálogo: $e')),
        data: (items) {
          final allGenres = <String>{
            for (final item in items) ...item.genres,
          }.toList()
            ..sort();

          final filtered = items.where((item) {
            if (_typeFilter != 'all' && item.type != _typeFilter) return false;
            if (_selectedGenre != null &&
                !item.genres.contains(_selectedGenre)) {
              return false;
            }
            if (_query.trim().isNotEmpty) {
              final q = _query.trim().toLowerCase();
              final matchesTitle = item.title.toLowerCase().contains(q);
              final matchesOriginal =
                  (item.originalTitle ?? '').toLowerCase().contains(q);
              if (!matchesTitle && !matchesOriginal) return false;
            }
            return true;
          }).toList();

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Buscar películas o series...',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    ChoiceChip(
                      label: const Text('Todo'),
                      selected: _typeFilter == 'all',
                      onSelected: (_) => setState(() => _typeFilter = 'all'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Películas'),
                      selected: _typeFilter == 'movie',
                      onSelected: (_) => setState(() => _typeFilter = 'movie'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Series'),
                      selected: _typeFilter == 'series',
                      onSelected: (_) => setState(() => _typeFilter = 'series'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Animes'),
                      selected: _typeFilter == 'anime',
                      onSelected: (_) => setState(() => _typeFilter = 'anime'),
                    ),
                    if (allGenres.isNotEmpty) ...[
                      const VerticalDivider(width: 24),
                      for (final genre in allGenres) ...[
                        FilterChip(
                          label: Text(genre),
                          selected: _selectedGenre == genre,
                          onSelected: (selected) {
                            setState(
                              () => _selectedGenre = selected ? genre : null,
                            );
                          },
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: filtered.isEmpty
                    ? const Center(
                        child: Text(
                          'No se encontraron resultados.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final crossAxisCount =
                              (constraints.maxWidth / 160).floor().clamp(2, 7);
                          return GridView.builder(
                            padding: const EdgeInsets.all(16),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: crossAxisCount,
                              childAspectRatio: 0.56,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 16,
                            ),
                            itemCount: filtered.length,
                            itemBuilder: (context, index) {
                              final item = filtered[index];
                              return PosterCard(
                                item: item,
                                width: double.infinity,
                                onTap: () => context.push('/media/${item.id}'),
                              );
                            },
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

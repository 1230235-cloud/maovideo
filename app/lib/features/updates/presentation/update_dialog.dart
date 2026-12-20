import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../data/update_service.dart';

Future<void> showUpdateAvailableDialog(
  BuildContext context, {
  required AppUpdateInfo updateInfo,
  required UpdateService updateService,
}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        backgroundColor: AppTheme.surface,
        title: Text('Nueva versión disponible (v${updateInfo.latestVersion})'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Versión instalada: v${updateInfo.currentVersion}',
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 13,
                ),
              ),
              if (updateInfo.releaseNotes.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Novedades:',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  updateInfo.releaseNotes,
                  style: const TextStyle(color: AppTheme.textSecondary),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Más tarde'),
          ),
          FilledButton.icon(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await updateService.openDownloadUrl(updateInfo.downloadUrl);
            },
            icon: const Icon(Icons.system_update),
            label: const Text('Descargar actualización'),
          ),
        ],
      );
    },
  );
}

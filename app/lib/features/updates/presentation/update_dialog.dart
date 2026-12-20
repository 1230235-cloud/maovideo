import 'dart:io';

import 'package:dio/dio.dart';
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
    barrierDismissible: false,
    builder: (ctx) => _UpdateDialog(
      updateInfo: updateInfo,
      updateService: updateService,
    ),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.updateInfo,
    required this.updateService,
  });

  final AppUpdateInfo updateInfo;
  final UpdateService updateService;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _downloading = false;
  double _progress = 0.0;
  String? _statusMessage;
  String? _errorMessage;
  CancelToken? _cancelToken;

  Future<void> _startUpdate() async {
    if (!Platform.isAndroid) {
      Navigator.of(context).pop();
      await widget.updateService.openDownloadUrl(widget.updateInfo.downloadUrl);
      return;
    }

    final token = CancelToken();
    setState(() {
      _downloading = true;
      _progress = 0.0;
      _errorMessage = null;
      _statusMessage = 'Descargando paquete de actualización...';
      _cancelToken = token;
    });

    try {
      final launched = await widget.updateService.downloadAndInstallAndroidApk(
        updateInfo: widget.updateInfo,
        cancelToken: token,
        onProgress: (p) {
          if (mounted) {
            setState(() => _progress = p);
          }
        },
      );

      if (!mounted) return;
      if (launched) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          _downloading = false;
          _statusMessage =
              'Activa el permiso "Instalar aplicaciones desconocidas" y regresa a Maovideo para continuar automáticamente.';
        });
      }
    } on DioException catch (e) {
      if (!mounted) return;
      if (CancelToken.isCancel(e)) {
        setState(() {
          _downloading = false;
          _statusMessage = null;
        });
      } else {
        setState(() {
          _downloading = false;
          _errorMessage = 'Error al descargar la actualización: ${e.message}';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _errorMessage = 'No se pudo instalar la actualización: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.updateInfo;
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: Text('Nueva versión disponible (v${info.latestVersion})'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Versión instalada: v${info.currentVersion}',
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
              ),
            ),
            if (info.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Novedades:',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                info.releaseNotes,
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            ],
            if (_downloading) ...[
              const SizedBox(height: 16),
              LinearProgressIndicator(
                value: _progress > 0 ? _progress : null,
                color: AppTheme.accent,
              ),
              const SizedBox(height: 8),
              Text(
                _progress > 0
                    ? 'Descargando... ${(_progress * 100).toStringAsFixed(0)}%'
                    : (_statusMessage ?? 'Descargando...'),
                style: const TextStyle(
                  color: AppTheme.textSecondary,
                  fontSize: 12,
                ),
              ),
            ] else if (_statusMessage != null) ...[
              const SizedBox(height: 14),
              Text(
                _statusMessage!,
                style: const TextStyle(color: Colors.amberAccent, fontSize: 13),
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _cancelToken?.cancel();
            Navigator.of(context).pop();
          },
          child: Text(_downloading ? 'Cancelar' : 'Más tarde'),
        ),
        if (!_downloading)
          FilledButton.icon(
            onPressed: _startUpdate,
            icon: const Icon(Icons.system_update),
            label: Text(
              Platform.isAndroid
                  ? 'Descargar e instalar'
                  : 'Descargar actualización',
            ),
          ),
      ],
    );
  }
}

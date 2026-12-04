import 'package:flutter/material.dart';

import '../services/print_file_service.dart';
import '../theme/app_theme.dart';

/// A ready-to-print file's preview picture (3MF thumbnail or drawn from the
/// mesh by the backend, GET /print-files/:id/preview) — the 3D-cube icon while
/// it loads or when the file has no preview.
class PrintFileThumb extends StatelessWidget {
  final String printFileId;
  final String? token;
  final double size;

  const PrintFileThumb({super.key, required this.printFileId, required this.token, this.size = 46});

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      color: AppColors.purple.withValues(alpha: 0.08),
      child: Icon(Icons.view_in_ar_rounded, size: size * 0.48, color: AppColors.purple),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        PrintFileService.previewUrl(printFileId),
        headers: token != null ? {'Authorization': 'Bearer $token'} : null,
        width: size,
        height: size,
        fit: BoxFit.cover,
        loadingBuilder: (_, child, progress) => progress == null ? child : fallback,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

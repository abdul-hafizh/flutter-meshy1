import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_controller.dart';
import '../services/terms_service.dart';
import '../theme/app_theme.dart';

/// Disclaimer under "Gunakan jasa edit" while it's unticked: without jasa edit
/// the store prints the file as it is. The text comes from the admin's Master
/// Syarat & Ketentuan (placement NO_EDIT_SERVICE); nothing shows when there's none.
class NoEditDisclaimer extends StatefulWidget {
  const NoEditDisclaimer({super.key});

  @override
  State<NoEditDisclaimer> createState() => _NoEditDisclaimerState();
}

class _NoEditDisclaimerState extends State<NoEditDisclaimer> {
  List<TermsEntry> _terms = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    try {
      final terms = await TermsService.active(token: token, placement: TermsService.placementNoEditService);
      if (mounted) setState(() => _terms = terms);
    } catch (_) {
      // Best-effort — the order still works without the disclaimer text.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_terms.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.orangeDeep.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.orangeDeep.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, size: 18, color: AppColors.orangeDeep),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (i, t) in _terms.indexed) ...[
                  if (i > 0) const SizedBox(height: 8),
                  if (t.title.isNotEmpty)
                    Text(
                      t.title,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                  Text(
                    t.content,
                    style: const TextStyle(fontSize: 12, height: 1.4, color: AppColors.textSecondary),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

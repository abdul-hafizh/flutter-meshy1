import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// "Aplikasi masih tahap beta" note on the Home page: some payment methods
/// (VA, QRIS) and automatic refunds (DOKU payout) are not fully live yet.
/// Closing it hides it until the app is opened again. Turn it off for good
/// with kShowBetaNotice (config/features.dart).
class BetaNotice extends StatefulWidget {
  const BetaNotice({super.key});

  @override
  State<BetaNotice> createState() => _BetaNoticeState();
}

class _BetaNoticeState extends State<BetaNotice> {
  static bool _closed = false;

  @override
  Widget build(BuildContext context) {
    if (_closed) return const SizedBox.shrink();
    const color = AppColors.orangeDeep;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, size: 18, color: color),
          const SizedBox(width: 8),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Aplikasi masih dalam tahap beta',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
                SizedBox(height: 4),
                Text(
                  'Beberapa fitur masih kami sempurnakan. Pembayaran lewat Virtual Account dan QRIS mungkin '
                  'belum selalu tersedia, dan pengembalian dana masih diproses manual melalui chat toko.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => setState(() => _closed = true),
            icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textSecondary),
            tooltip: 'Tutup',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

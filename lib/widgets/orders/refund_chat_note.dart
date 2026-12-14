import 'package:flutter/material.dart';

import '../../screens/chat/open_store_chat.dart';
import '../../theme/app_theme.dart';

/// Refunds are not paid out through the app yet (DOKU payout is not
/// available), so the customer settles the refund with the store over chat;
/// the store transfers it and Petope credits the store's balance.
const kRefundViaChatTitle = 'Pengembalian dana lewat chat toko';
const kRefundViaChatText =
    'Pengembalian dana belum bisa diproses otomatis lewat aplikasi. Setelah pengajuan disetujui, '
    'wajib hubungi toko melalui chat dan kirim nomor rekeningmu. Toko yang akan mentransfer dana '
    'pengembalian ke rekeningmu. Jika dana belum diterima, hubungi admin Petope.';

/// Asks the customer to acknowledge the chat-refund rule before the return
/// form opens. Returns true to continue.
Future<bool> confirmRefundViaChat(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.info_outline_rounded, color: AppColors.orangeDeep),
      title: const Text(kRefundViaChatTitle),
      content: const Text(kRefundViaChatText),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Batal')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Saya Mengerti')),
      ],
    ),
  );
  return ok == true;
}

/// Warning box with the chat-refund rule and a "Chat Toko" button.
class RefundViaChatNote extends StatelessWidget {
  /// The store's User.Id; null hides the chat button.
  final String? merchantId;

  const RefundViaChatNote({super.key, this.merchantId});

  @override
  Widget build(BuildContext context) {
    const color = AppColors.orangeDeep;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: color),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  kRefundViaChatTitle,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(kRefundViaChatText, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          if (merchantId != null && merchantId!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => openStoreChat(context, merchantId!),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                label: const Text('Chat Toko'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: color,
                  side: BorderSide(color: color.withValues(alpha: 0.5)),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

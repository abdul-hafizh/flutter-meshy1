import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Shopee-style action row: Chat | Keranjang | a big "Beli Sekarang" with the
/// price under it. [sticky] = pinned to the bottom of a screen (shadow +
/// safe area); otherwise a rounded box that sits inside the page.
class BuyActionBar extends StatelessWidget {
  final VoidCallback? onChat;
  final bool chatting;
  final VoidCallback? onAddToCart;
  final bool addingToCart;
  final String cartLabel;
  final VoidCallback? onBuy;
  final bool buying;
  final String buyLabel;
  final String? priceLabel;
  final bool sticky;

  const BuyActionBar({
    super.key,
    this.onChat,
    this.chatting = false,
    this.onAddToCart,
    this.addingToCart = false,
    this.cartLabel = 'Keranjang',
    this.onBuy,
    this.buying = false,
    this.buyLabel = 'Beli Sekarang',
    this.priceLabel,
    this.sticky = false,
  });

  @override
  Widget build(BuildContext context) {
    final busy = addingToCart || buying;
    final buyEnabled = onBuy != null && !busy;
    final row = SizedBox(
      height: 64,
      child: Row(
        children: [
          _BarIconButton(
            icon: Icons.chat_bubble_outline_rounded,
            label: 'Chat',
            loading: chatting,
            onTap: chatting ? null : onChat,
          ),
          Container(width: 1, height: 32, color: AppColors.border),
          _BarIconButton(
            icon: Icons.add_shopping_cart_rounded,
            label: cartLabel,
            loading: addingToCart,
            onTap: busy ? null : onAddToCart,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 10, 8),
              child: Material(
                color: onBuy != null ? AppColors.orangeDeep : AppColors.textFaint,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: buyEnabled ? onBuy : null,
                  child: Center(
                    child: buying
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  buyLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700),
                                ),
                                if (priceLabel != null)
                                  Text(
                                    priceLabel!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                                  ),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (!sticky) {
      return Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: row,
      );
    }
    return Material(
      color: AppColors.surface,
      elevation: 12,
      child: SafeArea(top: false, child: row),
    );
  }
}

class _BarIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool loading;
  final VoidCallback? onTap;

  const _BarIconButton({required this.icon, required this.label, required this.loading, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = onTap == null && !loading ? AppColors.textFaint : AppColors.purple;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            loading
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(icon, size: 24, color: color),
            const SizedBox(height: 3),
            Text(label, maxLines: 1, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
          ],
        ),
      ),
    );
  }
}

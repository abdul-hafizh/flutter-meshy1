import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/physical_order.dart';
import '../../providers/auth_controller.dart';
import '../../providers/cart_controller.dart';
import '../../screens/cart/cart_screen.dart';
import '../../screens/chat/open_store_chat.dart';
import '../../screens/orders/order_detail_screen.dart' show ShipmentCard;
import '../../services/auth_service.dart' show ApiException;
import '../../services/cart_service.dart';
import '../../services/order_service.dart';
import '../../theme/app_theme.dart';
import '../design_cart_sheet.dart';
import '../gradient_button.dart';

/// The buttons that go with an order's status: Dikemas → "Hubungi Penjual",
/// Dikirim → "Lacak", Selesai → "Beli Lagi" and (until rated) "Nilai".
/// Nothing for the other statuses.
class OrderActions extends StatefulWidget {
  final PhysicalOrder order;

  /// On the order's own page, which already has the tracking and rating forms.
  final bool inDetail;

  /// The order was rated.
  final VoidCallback? onRated;

  const OrderActions({super.key, required this.order, this.inDetail = false, this.onRated});

  /// Whether there is any button to show.
  static bool hasAny(PhysicalOrder order, {bool inDetail = false}) => switch (order.tab) {
        OrderTab.packing => _merchantId(order) != null,
        OrderTab.shipped => !inDetail && order.primaryShipment != null,
        OrderTab.completed || OrderTab.review => true,
        _ => false,
      };

  static String? _merchantId(PhysicalOrder order) {
    final id = order.merchant?.id;
    return id == null || id.isEmpty ? null : id;
  }

  @override
  State<OrderActions> createState() => _OrderActionsState();
}

class _OrderActionsState extends State<OrderActions> {
  bool _busy = false;

  PhysicalOrder get _order => widget.order;

  void _snack(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chat() => openStoreChat(context, OrderActions._merchantId(_order)!);

  Future<void> _track() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        backgroundColor: AppColors.background,
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        builder: (_) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SizedBox(width: double.infinity, child: ShipmentCard(shipment: _order.primaryShipment, autoTrack: true)),
          ),
        ),
      );

  Future<void> _rate() async {
    final rated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _RatingSheet(orderId: _order.id),
    );
    if (rated != true) return;
    _snack('Terima kasih atas penilaianmu.');
    widget.onRated?.call();
  }

  /// Puts the order's products and AI designs back in the cart and opens it
  /// with just those ticked. A ready-to-print file has no price of its own —
  /// it's ordered again over the store's chat.
  Future<void> _buyAgain() async {
    final auth = context.read<AuthController>();
    final token = auth.token;
    final userId = auth.user?.id.toLowerCase();
    if (token == null) return;

    final cartIds = <String>{};
    final problems = <String>[];
    var added = false;
    var viaChat = false;
    for (final item in _order.items) {
      final product = item.product;
      final model = item.aiModel;
      if (product != null) {
        try {
          // replace: the line gets this order's quantity, however often it's pressed.
          final result = await CartService.add(
            token: token,
            productId: product.id,
            variantId: item.variantId,
            quantity: item.quantity ?? 1,
            replace: true,
          );
          if (!mounted) return;
          context.read<CartController>().setCount(result.count);
          added = true;
          if (result.itemId != null) cartIds.add(result.itemId!);
        } on ApiException catch (e) {
          if (!mounted) return;
          problems.add('${product.name}: ${e.message}');
        }
      } else if (model != null && item.aiOwnerUserId != null && item.aiOwnerUserId!.toLowerCase() == userId) {
        // Material and quantity are picked again (prices may have changed).
        final id = await showDesignCartSheet(context, aiModelId: model.id);
        if (!mounted) return;
        if (id != null) {
          added = true;
          if (id.isNotEmpty) cartIds.add(id);
        }
      } else {
        viaChat = true;
      }
    }

    if (viaChat && !added && problems.isEmpty) {
      if (OrderActions._merchantId(_order) == null) {
        _snack('Toko pesanan ini sudah tidak tersedia.');
        return;
      }
      _snack('File siap print dipesan lagi lewat chat: kirim filenya ke toko untuk mendapat penawaran.');
      await _chat();
      return;
    }
    if (viaChat && added) problems.add('File siap print dipesan lagi lewat chat toko.');
    if (problems.isNotEmpty) _snack(problems.join('\n'));
    if (!added) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CartScreen(selectOnly: cartIds.isEmpty ? null : cartIds)),
    );
  }

  Widget _button(String label, IconData icon, Future<void> Function() action, {bool filled = false}) {
    final style = ButtonStyle(
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
      visualDensity: VisualDensity.compact,
      textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
      side: filled ? null : const WidgetStatePropertyAll(BorderSide(color: AppColors.purple)),
      foregroundColor: filled ? null : const WidgetStatePropertyAll(AppColors.purple),
    );
    final onPressed = _busy ? null : () => _run(action);
    final iconWidget = Icon(icon, size: 16);
    return filled
        ? FilledButton.icon(
            onPressed: onPressed,
            icon: iconWidget,
            label: Text(label),
            style: style.merge(FilledButton.styleFrom(backgroundColor: AppColors.purple)),
          )
        : OutlinedButton.icon(onPressed: onPressed, icon: iconWidget, label: Text(label), style: style);
  }

  @override
  Widget build(BuildContext context) {
    if (!OrderActions.hasAny(_order, inDetail: widget.inDetail)) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 6,
      children: [
        if (_busy) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ...switch (_order.tab) {
          OrderTab.packing => [_button('Hubungi Penjual', Icons.chat_bubble_outline_rounded, _chat)],
          OrderTab.shipped => [_button('Lacak', Icons.local_shipping_outlined, _track)],
          _ => [
              if (!widget.inDetail && _order.awaitsRating) _button('Nilai', Icons.star_border_rounded, _rate),
              _button('Beli Lagi', Icons.shopping_bag_outlined, _buyAgain, filled: true),
            ],
        },
      ],
    );
  }
}

/// Stars and a comment for one order. Pops true once it's saved.
class _RatingSheet extends StatefulWidget {
  final String orderId;

  const _RatingSheet({required this.orderId});

  @override
  State<_RatingSheet> createState() => _RatingSheetState();
}

class _RatingSheetState extends State<_RatingSheet> {
  final _comment = TextEditingController();
  int _stars = 0;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await OrderService.rate(token: token, orderId: widget.orderId, rating: _stars, ratingNotes: _comment.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Gagal mengirim penilaian. Coba lagi.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Beri Penilaian', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (int i = 1; i <= 5; i++)
                  IconButton(
                    tooltip: '$i bintang',
                    onPressed: _sending ? null : () => setState(() => _stars = i),
                    icon: Icon(i <= _stars ? Icons.star_rounded : Icons.star_outline_rounded, color: AppColors.orange, size: 34),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _comment,
              maxLines: 3,
              maxLength: 255,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'Tulis komentar tentang pesananmu (opsional)',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            if (_error != null) Text(_error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFE0453A))),
            const SizedBox(height: 8),
            GradientButton(
              label: _sending ? 'Mengirim...' : 'Kirim Penilaian',
              height: 46,
              onPressed: _stars > 0 && !_sending ? _send : null,
            ),
          ],
        ),
      ),
    );
  }
}

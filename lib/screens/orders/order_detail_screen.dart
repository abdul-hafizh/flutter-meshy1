import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:model_viewer_plus/model_viewer_plus.dart';
import 'package:provider/provider.dart';

import '../../models/nearby_merchant.dart';
import '../../models/physical_order.dart';
import '../../providers/auth_controller.dart';
import '../../services/api_config.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/merchant_service.dart';
import '../../services/order_return_service.dart';
import '../../services/order_service.dart';
import '../../services/shipment_tracking_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/checkout/shipping_widgets.dart' show rupiahLabel;
import '../../widgets/print_file_thumb.dart';
import '../../widgets/store_presence.dart';
import '../../widgets/chat/print_file_sheet.dart' show ReferenceImageStrip;
import '../../widgets/gradient_button.dart';
import '../../widgets/orders/order_actions.dart';
import '../../widgets/orders/refund_chat_note.dart';
import '../../widgets/membership_discount_note.dart';
import '../../widgets/store_picker.dart' show StoreSummaryTile;
import '../../widgets/store_status.dart';
import 'checkout_screen.dart';
import 'invoice_screen.dart';
import 'order_return_screen.dart';

/// Renders inline inside the "Pesanan Fisik" tab (not pushed as its own
/// route) — same convention as `JobDetailView` for AI jobs, so the bottom
/// navigation bar stays visible while viewing an order.
class OrderDetailView extends StatefulWidget {
  final String orderId;
  final VoidCallback onBack;

  /// The order as just loaded — the list behind it may be out of date
  /// (rated, received, cancelled here).
  final ValueChanged<PhysicalOrder>? onLoaded;

  /// Opened with "Lacak": the shipment comes first, its tracking already loaded.
  final bool showTracking;

  const OrderDetailView({super.key, required this.orderId, required this.onBack, this.onLoaded, this.showTracking = false});

  @override
  State<OrderDetailView> createState() => _OrderDetailViewState();
}

class _OrderDetailViewState extends State<OrderDetailView> {
  bool _loading = true;
  String? _error;
  PhysicalOrder? _order;

  int _selectedRating = 0;
  final _ratingCommentController = TextEditingController();
  bool _submittingRating = false;
  bool _confirmingReceipt = false;
  bool _cancelling = false;

  // Polls while the order has no price yet, so the "menunggu konfirmasi
  // harga" banner clears on its own once the merchant quotes it. Kept
  // fairly infrequent — this hits the heavily-joined order-detail endpoint
  // (AIModel previews/files, shipments, payments, status history, ...), and
  // a customer may realistically leave this screen open for a while waiting
  // on a merchant, so a tight interval adds up to real backend load.
  Timer? _pollTimer;
  static const _pollInterval = Duration(seconds: 20);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _ratingCommentController.dispose();
    super.dispose();
  }

  String? get _token => context.read<AuthController>().token;

  void _scheduleNextPoll() {
    _pollTimer?.cancel();
    final order = _order;
    if (order == null || order.isPriced) return;
    _pollTimer = Timer(_pollInterval, _pollTick);
  }

  Future<void> _pollTick() async {
    final token = _token;
    if (token == null) return;
    try {
      final order = await OrderService.getById(token: token, orderId: widget.orderId);
      if (mounted) setState(() => _order = order);
    } catch (_) {
      // Best-effort — try again next tick.
    }
    _scheduleNextPoll();
  }

  Future<void> _load() async {
    final token = _token;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final order = await OrderService.getById(token: token, orderId: widget.orderId);
      if (!mounted) return;
      setState(() => _order = order);
      widget.onLoaded?.call(order);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Gagal memuat detail pesanan.');
    } finally {
      if (mounted) setState(() => _loading = false);
      _scheduleNextPoll();
    }
  }

  Future<void> _openCheckout() async {
    final order = _order;
    if (order == null) return;
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => CheckoutScreen(order: order)),
    );
    if (done == true) _load();
  }

  Future<void> _confirmReceipt() async {
    final token = _token;
    final order = _order;
    if (token == null || order == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Konfirmasi Pesanan Diterima'),
        content: const Text(
          'Pastikan barang sudah kamu terima dalam kondisi baik. Setelah dikonfirmasi, pesanan akan ditandai selesai dan tidak bisa dibatalkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Ya, Sudah Diterima'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _confirmingReceipt = true);
    try {
      await OrderService.confirmReceipt(token: token, orderId: order.id);
      // Reloaded: only the detail says what's allowed next (rating, return).
      if (mounted) await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gagal mengonfirmasi pesanan. Coba lagi.')));
    } finally {
      if (mounted) setState(() => _confirmingReceipt = false);
    }
  }

  Future<void> _cancelOrder() async {
    final token = _token;
    final order = _order;
    if (token == null || order == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Batalkan pesanan?'),
        content: const Text('Pesanan yang dibatalkan tidak bisa dipulihkan.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Tidak')),
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Ya, Batalkan')),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _cancelling = true);
    try {
      await OrderService.cancel(
        token: token,
        orderId: order.id,
      );
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gagal membatalkan pesanan. Coba lagi.')));
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  Future<void> _submitRating() async {
    final token = _token;
    final order = _order;
    if (token == null || order == null || _selectedRating == 0) return;
    setState(() => _submittingRating = true);
    try {
      await OrderService.rate(
        token: token,
        orderId: order.id,
        rating: _selectedRating,
        ratingNotes: _ratingCommentController.text,
      );
      await _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gagal mengirim penilaian. Coba lagi.')));
    } finally {
      if (mounted) setState(() => _submittingRating = false);
    }
  }

  Future<void> _openReturnForm() async {
    final order = _order;
    if (order == null) return;
    // DOKU payout isn't available: the refund is settled with the store over chat.
    if (!await confirmRefundViaChat(context) || !mounted) return;
    final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => OrderReturnScreen(order: order)));
    if (sent == true && mounted) await _load();
  }

  /// Approved return: the customer enters the courier and resi of the parcel back.
  Future<void> _openShipBack() async {
    final r = _order?.returnInfo;
    final token = _token;
    if (r == null || token == null) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ShipBackSheet(token: token, returnId: r.id),
    );
    if (saved == true && mounted) await _load();
  }

  /// "Terbitkan Resi Retur": shows the courier Petope picks and its cost
  /// (deducted from the refund), then books it (drop off at an agent).
  Future<void> _bookReturnShipping() async {
    final r = _order?.returnInfo;
    final token = _token;
    if (r == null || token == null) return;
    final messenger = ScaffoldMessenger.of(context);
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
    ReturnShippingQuote? quote;
    String? error;
    try {
      quote = await OrderReturnService.shippingQuote(token: token, returnId: r.id);
    } on ApiException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Gagal memuat ongkir retur. Coba lagi.';
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    if (quote == null) {
      messenger.showSnackBar(SnackBar(content: Text(error ?? 'Gagal memuat ongkir retur.')));
      return;
    }
    final q = quote;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Terbitkan Resi Retur?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _MoneyRow('Kurir', q.courierLabel),
            if (q.duration != null && q.duration!.isNotEmpty) _MoneyRow('Estimasi', q.duration!),
            _MoneyRow('Ongkir retur', rupiahLabel(q.shippingCost)),
            const Divider(height: 16),
            _MoneyRow('Dibayar', rupiahLabel(q.paidAmount)),
            _MoneyRow('Ongkir retur (dipotong)', '− ${rupiahLabel(q.shippingCost)}'),
            _MoneyRow('Dana dikembalikan', rupiahLabel(q.refundAmount)),
            const SizedBox(height: 10),
            Text(
              'Ongkir retur ditanggung pembeli dan dipotong dari dana pengembalian. Setelah resi terbit, kemas barang, '
              'tempel atau tunjukkan label resinya, lalu antar paket ke agen ${q.courierName} terdekat'
              '${q.storeName != null ? ' — paket dikirim ke ${q.storeName}' : ''}.',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Batal')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.purple),
            child: const Text('Terbitkan'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    showDialog<void>(context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
    String message;
    try {
      message = await OrderReturnService.bookShipping(token: token, returnId: r.id);
    } on ApiException catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Gagal menerbitkan resi retur. Muat ulang pesanan lalu coba lagi.';
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(content: Text(message)));
    await _load();
  }

  /// The resi retur label (PDF): view, save or share.
  void _openReturnLabel() {
    final order = _order;
    final r = order?.returnInfo;
    if (order == null || r == null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => InvoiceScreen(
        orderId: order.id,
        title: 'Label Resi Retur',
        loader: (token) => OrderReturnService.label(token: token, returnId: r.id),
      ),
    ));
  }

  String _rupiah(int v) {
    final s = v.toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final posFromEnd = s.length - i;
      buf.write(s[i]);
      if (posFromEnd > 1 && posFromEnd % 3 == 1) buf.write('.');
    }
    return 'Rp $buf';
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
          child: Row(
            children: [
              IconButton(
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back_rounded, color: AppColors.textPrimary),
              ),
              const Expanded(
                child: Text(
                  'Detail Pesanan',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
              ),
              IconButton(
                tooltip: 'Muat ulang',
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded, color: AppColors.textPrimary),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? _ErrorState(message: _error!, onRetry: _load)
                  : order == null
                      ? const SizedBox.shrink()
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        order.titleFor(customerUserId: context.read<AuthController>().user?.id),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                                      ),
                                      if (order.orderNumber != null) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          order.orderNumber!,
                                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                if (order.status != null) _StatusPill(status: order.status!, label: order.statusLabel),
                              ],
                            ),
                            const SizedBox(height: 16),
                            if (widget.showTracking) ...[
                              ShipmentCard(shipment: order.primaryShipment, autoTrack: true),
                              const SizedBox(height: 16),
                            ],
                            _ModelPreview(item: order.primaryItem),
                            if (order.primaryItem?.colorTypeLabel != null) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  const Icon(Icons.palette_outlined, size: 16, color: AppColors.textSecondary),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Jenis warna: ${order.primaryItem!.colorTypeLabel}',
                                    style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                                  ),
                                ],
                              ),
                            ],
                            if (order.hasEditService) ...[
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  const Icon(Icons.design_services_outlined, size: 16, color: AppColors.textSecondary),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      order.editServiceTotal > 0
                                          ? 'Jasa edit: ${rupiahLabel(order.editServiceTotal)} (sudah termasuk di total)'
                                          : 'Jasa edit: tarif ditambahkan saat toko mengonfirmasi',
                                      style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            if (order.primaryItem?.aiJobId != null && order.primaryItem!.aiPromptImageIds.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _PromptImagesCard(
                                jobId: order.primaryItem!.aiJobId!,
                                imageIds: order.primaryItem!.aiPromptImageIds,
                                token: _token,
                              ),
                            ],
                            if (order.printFiles.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              _PrintFilesCard(files: order.printFiles),
                            ],
                            if (order.merchant != null) ...[
                              const SizedBox(height: 14),
                              _MerchantSummaryCard(merchant: order.merchant!),
                            ],
                            if (OrderActions.hasAny(order)) ...[
                              const SizedBox(height: 10),
                              OrderActions(order: order, inDetail: true),
                            ],
                            if (!order.isCompleted && !order.isCancelled && order.merchant?.operatingStatus?.isClosed == true) ...[
                              const SizedBox(height: 12),
                              ClosedStoreNotice(status: order.merchant!.operatingStatus),
                            ],
                            if (order.autoCancel != null && !order.isCancelled) ...[
                              const SizedBox(height: 12),
                              _AutoCancelNotice(info: order.autoCancel!),
                            ],
                            if (order.refund != null) ...[
                              const SizedBox(height: 12),
                              _CancelRefundCard(refund: order.refund!),
                            ],
                            if (order.isPaid) ...[
                              const SizedBox(height: 14),
                              OutlinedButton.icon(
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => InvoiceScreen(orderId: order.id)),
                                ),
                                icon: const Icon(Icons.receipt_long_rounded, size: 18),
                                label: const Text('Lihat Invoice'),
                              ),
                            ],
                            const SizedBox(height: 18),
                            _ActionArea(
                              order: order,
                              showShipment: !widget.showTracking,
                              onCheckout: _openCheckout,
                              selectedRating: _selectedRating,
                              ratingCommentController: _ratingCommentController,
                              onRatingChanged: (v) => setState(() => _selectedRating = v),
                              submittingRating: _submittingRating,
                              onSubmitRating: _submitRating,
                              confirmingReceipt: _confirmingReceipt,
                              onConfirmReceipt: _confirmReceipt,
                              cancelling: _cancelling,
                              onCancel: _cancelOrder,
                              rupiah: _rupiah,
                            ),
                            if (order.returnInfo != null || order.canRequestReturn) ...[
                              const SizedBox(height: 14),
                              _ReturnSection(
                                order: order,
                                token: _token,
                                onRequest: _openReturnForm,
                                onShipBack: _openShipBack,
                                onBookShipping: _bookReturnShipping,
                                onLabel: _openReturnLabel,
                              ),
                            ],
                            if (order.statusHistories.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              const Text(
                                'Riwayat Status',
                                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                              ),
                              const SizedBox(height: 10),
                              for (final entry in order.statusHistories)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.circle, size: 8, color: AppColors.purple),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          entry.remarks?.isNotEmpty == true ? entry.remarks! : 'Status diperbarui',
                                          style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                        ),
        ),
      ],
    );
  }
}

/// The customer's own photos an image-to-3D design was prompted with.
class _PromptImagesCard extends StatelessWidget {
  final String jobId;
  final List<String> imageIds;
  final String? token;

  const _PromptImagesCard({required this.jobId, required this.imageIds, required this.token});

  Widget _image(String id, {BoxFit fit = BoxFit.cover}) => Image.network(
        '${ApiConfig.baseUrl}/ai/jobs/$jobId/images/$id',
        headers: token != null ? {'Authorization': 'Bearer $token'} : null,
        fit: fit,
        errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined, color: AppColors.textFaint)),
      );

  void _open(BuildContext context, String id) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            InteractiveViewer(child: _image(id, fit: BoxFit.contain)),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                onPressed: () => Navigator.of(ctx).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Gambar Prompt', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
          const SizedBox(height: 2),
          const Text(
            'Gambar asli yang kamu kirim untuk membuat desain ini.',
            style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final id in imageIds)
                GestureDetector(
                  onTap: () => _open(context, id),
                  child: Container(
                    width: 84,
                    height: 84,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: _image(id),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Pengembalian: the request's status, what was sent and the store's reply —
/// or, when allowed, the "Ajukan Pengembalian" button.
class _ReturnSection extends StatelessWidget {
  final PhysicalOrder order;
  final String? token;
  final VoidCallback onRequest;
  final VoidCallback onShipBack;
  final VoidCallback onBookShipping;
  final VoidCallback onLabel;

  const _ReturnSection({
    required this.order,
    required this.token,
    required this.onRequest,
    required this.onShipBack,
    required this.onBookShipping,
    required this.onLabel,
  });

  static String _date(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  Color _statusColor(String status) => switch (status) {
        'REFUNDED' => AppColors.success,
        'REJECTED' => const Color(0xFFE0453A),
        'APPROVED' || 'ITEM_SHIPPED' || 'ITEM_RECEIVED' => AppColors.info,
        _ => AppColors.orangeDeep,
      };

  static String _badge(OrderReturnInfo r) => switch (r.status) {
        'REQUESTED' when r.appeal?.pending == true => 'Ditinjau Admin',
        'REQUESTED' => 'Menunggu Toko',
        'APPROVED' => r.shippingRequired ? 'Kirim Balik' : 'Disetujui',
        'ITEM_SHIPPED' => 'Dikirim Balik',
        'ITEM_RECEIVED' => 'Diterima Toko',
        'REJECTED' => 'Ditolak',
        _ => 'Selesai',
      };

  @override
  Widget build(BuildContext context) {
    final r = order.returnInfo;
    if (r == null) {
      final deadline = order.returnDeadline;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            onPressed: onRequest,
            icon: const Icon(Icons.assignment_return_outlined, size: 18),
            label: const Text('Ajukan Pengembalian'),
          ),
          if (deadline != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Barang rusak atau tidak sesuai? Ajukan pengembalian sebelum ${_date(deadline)}.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
              ),
            ),
        ],
      );
    }

    final color = _statusColor(r.status);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.assignment_return_outlined, size: 18, color: AppColors.purple),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Pengembalian', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
                child: Text(_badge(r), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(r.label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(height: 6),
          Text(r.reason, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
          Text(r.description, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          if (r.imageIds.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final id in r.imageIds)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      OrderReturnService.imageUrl(r.id, id),
                      headers: token != null ? {'Authorization': 'Bearer $token'} : null,
                      width: 64,
                      height: 64,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 64,
                        height: 64,
                        color: AppColors.surfaceMuted,
                        child: const Icon(Icons.broken_image_outlined, color: AppColors.textFaint),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (r.appeal != null && r.status == 'REQUESTED') ...[
            const SizedBox(height: 8),
            _AppealNote(a: r.appeal!),
          ],
          if (r.merchantNote != null && r.merchantNote!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Tanggapan toko: ${r.merchantNote}', style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary)),
          ],
          if (r.adminNote != null && r.adminNote!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('Catatan Petope: ${r.adminNote}', style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary)),
          ],
          if (r.status != 'REJECTED' && r.status != 'REFUNDED') ...[
            const SizedBox(height: 10),
            RefundViaChatNote(merchantId: order.merchant?.id),
          ],
          if (r.awaitingShipBack) ...[
            const SizedBox(height: 10),
            _ShipBackInfo(r: r, onShipBack: onShipBack, onBookShipping: onBookShipping, onLabel: onLabel, date: _date),
          ],
          if (r.returnShipment != null && !r.awaitingShipBack) ...[
            const SizedBox(height: 8),
            _ReturnShipmentLine(returnId: r.id, s: r.returnShipment!, onLabel: onLabel),
            if (r.itemReceivedAt != null)
              Text('Diterima toko ${_date(r.itemReceivedAt!)}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ] else if (r.returnShipment == null && r.returnTrackingNumber != null && r.returnTrackingNumber!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Dikirim balik: ${r.returnCourier ?? '-'} · resi ${r.returnTrackingNumber}'
              '${r.returnShippedAt != null ? ' (${_date(r.returnShippedAt!)})' : ''}',
              style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary),
            ),
            if (r.itemReceivedAt != null)
              Text('Diterima toko ${_date(r.itemReceivedAt!)}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ],
          if (r.refundAmount > 0 && r.status != 'REJECTED') ...[
            const SizedBox(height: 10),
            if (r.deductions.isNotEmpty) ...[
              _MoneyRow(r.deductions.every((d) => d.isReturnShipping) ? 'Dibayar' : 'Dibayar (tanpa ongkir)', rupiahLabel(r.paidAmount)),
              for (final d in r.deductions) _MoneyRow(d.label, '− ${rupiahLabel(d.amount)}'),
              const SizedBox(height: 2),
            ],
            Text(
              r.status == 'REFUNDED'
                  ? 'Dana ${rupiahLabel(r.refundAmount)} sudah dikembalikan${r.refundedAt != null ? ' pada ${_date(r.refundedAt!)}' : ''}.'
                  : r.shippingRequired && r.status != 'ITEM_RECEIVED'
                      ? 'Dana dikembalikan setelah toko menerima barang: ${rupiahLabel(r.refundAmount)}'
                      : 'Dana yang dikembalikan: ${rupiahLabel(r.refundAmount)}',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
            // Returns asked before the full-refund rule still carry their deductions (and no shipping).
            Text(
              r.deductions.isEmpty
                  ? 'Dana dikembalikan penuh, termasuk ongkos kirim pesanan.'
                  : r.deductions.every((d) => d.isReturnShipping)
                      ? 'Ongkos kirim pesanan ikut dikembalikan; ongkir retur dipotong dari dana.'
                      : 'Ongkos kirim pesanan tidak dikembalikan.',
              style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

/// The ready-to-print files this order is made from (Pesanan Custom).
class _PrintFilesCard extends StatelessWidget {
  final List<OrderPrintFile> files;

  const _PrintFilesCard({required this.files});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('File yang Dicetak', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
          const SizedBox(height: 8),
          for (final f in files)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PrintFileThumb(printFileId: f.id, token: context.read<AuthController>().token, size: 52),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          f.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                        ),
                        Text(
                          [f.sizeLabel, if (f.materialName != null) 'Bahan ${f.materialName}', '${f.quantity} pcs'].join(' · '),
                          style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                        ),
                        if (f.imageIds.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          ReferenceImageStrip(
                            printFileId: f.id,
                            imageIds: f.imageIds,
                            token: context.read<AuthController>().token,
                            size: 48,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ModelPreview extends StatefulWidget {
  final PhysicalOrderItem? item;

  const _ModelPreview({required this.item});

  @override
  State<_ModelPreview> createState() => _ModelPreviewState();
}

class _ModelPreviewState extends State<_ModelPreview> {
  /// null = still checking. Old Meshy files can be gone; then the preview
  /// image (or an icon) is shown instead of an empty 3D viewer.
  bool? _modelAvailable;
  String? _checkedSrc;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(covariant _ModelPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item?.aiModel?.glbViewerSrc != _checkedSrc) _check();
  }

  Future<void> _check() async {
    final src = widget.item?.aiModel?.glbViewerSrc;
    _checkedSrc = src;
    if (src == null) return;
    setState(() => _modelAvailable = null);
    bool ok;
    try {
      // The first request copies the file to our server — allow time for it.
      final res = await http.head(Uri.parse(src)).timeout(const Duration(seconds: 60));
      ok = res.statusCode == 200;
    } catch (_) {
      ok = false;
    }
    if (mounted && _checkedSrc == src) setState(() => _modelAvailable = ok);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final viewerSrc = item?.aiModel?.glbViewerSrc;
    if (viewerSrc != null && _modelAvailable == null) {
      return Container(
        height: 260,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.surfaceMuted, borderRadius: BorderRadius.circular(20)),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.4)),
            SizedBox(height: 10),
            Text('Memuat model 3D…', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ],
        ),
      );
    }
    if (viewerSrc != null && _modelAvailable == false) {
      final preview = item?.aiModel?.previewUrl;
      return Column(
        children: [
          if (preview != null && preview.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Image.network(
                preview,
                height: 220,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const _ModelPreviewFallback(),
              ),
            )
          else
            const _ModelPreviewFallback(),
          const SizedBox(height: 6),
          const Text(
            'File model 3D sudah tidak tersedia untuk ditampilkan.',
            style: TextStyle(fontSize: 11.5, color: AppColors.textFaint),
          ),
        ],
      );
    }
    if (viewerSrc != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Container(
          height: 260,
          color: AppColors.surfaceMuted,
          child: ModelViewer(
            key: ValueKey(viewerSrc),
            src: viewerSrc,
            alt: 'Model 3D pesanan',
            autoRotate: true,
            cameraControls: true,
            backgroundColor: AppColors.surfaceMuted,
            exposure: 0.75,
          ),
        ),
      );
    }
    final productThumb = item?.product?.thumbnailUrl;
    if (productThumb != null && productThumb.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Image.network(
          ApiConfig.assetUrl(productThumb),
          height: 220,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const _ModelPreviewFallback(),
        ),
      );
    }
    return const _ModelPreviewFallback();
  }
}

class _ModelPreviewFallback extends StatelessWidget {
  const _ModelPreviewFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 160,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: const Icon(Icons.view_in_ar_rounded, size: 34, color: AppColors.textFaint),
    );
  }
}

/// The order's store as the store list shows it: photo (icon when none),
/// name, city, rating and total grams sold. Falls back to the name-only card
/// while loading or if the store can't be loaded.
class _MerchantSummaryCard extends StatefulWidget {
  final OrderMerchantInfo merchant;

  const _MerchantSummaryCard({required this.merchant});

  @override
  State<_MerchantSummaryCard> createState() => _MerchantSummaryCardState();
}

class _MerchantSummaryCardState extends State<_MerchantSummaryCard> {
  Future<NearbyMerchant>? _summary;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final token = context.read<AuthController>().token;
    if (_summary == null && token != null && widget.merchant.id.isNotEmpty) {
      _summary = MerchantService.summary(token: token, merchantId: widget.merchant.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<NearbyMerchant>(
      future: _summary,
      builder: (context, snap) {
        final store = snap.data;
        if (store == null) return _MerchantCard(merchant: widget.merchant);
        return StoreSummaryTile(store: store, trailing: const SizedBox.shrink());
      },
    );
  }
}

class _MerchantCard extends StatelessWidget {
  final OrderMerchantInfo merchant;

  const _MerchantCard({required this.merchant});


  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: merchant.id.isEmpty ? null : () => openStoreProfile(context, merchant.id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              StoreAvatar(merchantId: merchant.id, avatar: merchant.avatar, radius: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      merchant.fullName,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    StorePresenceLine(merchantId: merchant.id, fontSize: 11.5),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }
}

/// Courier/service summary plus an on-demand "Lacak Paket" button that pulls
/// live tracking history from Biteship (only populated once payment is
/// confirmed — see PaymentController.applyPaymentStatusTransition on the
/// backend, which is what actually books the shipment).
class ShipmentCard extends StatefulWidget {
  final ShipmentInfo? shipment;

  /// Loads the tracking right away (the list's "Lacak" button).
  final bool autoTrack;

  const ShipmentCard({super.key, required this.shipment, this.autoTrack = false});

  @override
  State<ShipmentCard> createState() => _ShipmentCardState();
}

class _ShipmentCardState extends State<ShipmentCard> {
  bool _loading = false;
  String? _error;
  ShipmentTrackingResult? _result;

  @override
  void initState() {
    super.initState();
    if (widget.autoTrack && (widget.shipment?.trackingNumber ?? '').isNotEmpty) _track();
  }

  Future<void> _track() async {
    final shipment = widget.shipment;
    final token = context.read<AuthController>().token;
    if (shipment == null || token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ShipmentTrackingService.track(token: token, shipmentId: shipment.id);
      if (!mounted) return;
      setState(() => _result = result);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Gagal memuat tracking. Coba lagi.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openPhoto(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            InteractiveViewer(child: Image.network(url, fit: BoxFit.contain)),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(onPressed: () => Navigator.of(ctx).pop(), icon: const Icon(Icons.close_rounded)),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime? dt) {
    if (dt == null) return '';
    // Biteship sends UTC; show the phone's local time (WIB, …) like Biteship's own tracking page.
    final t = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}-${two(t.month)}-${t.year} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  @override
  Widget build(BuildContext context) {
    final shipment = widget.shipment;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Pengiriman', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
          const SizedBox(height: 8),
          if (shipment == null)
            const Text('Belum ada info pengiriman.', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary))
          else ...[
            Text(
              shipment.isPickup
                  ? 'Ambil di Toko (Gratis)'
                  : [shipment.courierCompany?.toUpperCase(), shipment.courierServiceName]
                      .where((s) => s != null && s.isNotEmpty)
                      .join(' · '),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 4),
            Text('Status: ${_result == null ? shipment.statusLabel : (_result!.statusLabel ?? shipmentStatusLabelFor(_result!.status))}', style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
            if (shipment.trackingNumber != null && shipment.trackingNumber!.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('No. Resi: ${shipment.trackingNumber}', style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _loading ? null : _track,
                icon: _loading
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.location_searching_rounded, size: 16),
                label: Text(_loading ? 'Memuat...' : 'Lacak Paket'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  side: const BorderSide(color: AppColors.purple),
                  foregroundColor: AppColors.purple,
                  textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(fontSize: 12, color: Color(0xFFE0453A))),
              ],
              if (_result != null && _result!.history.isEmpty) ...[
                const SizedBox(height: 8),
                const Text('Belum ada riwayat perjalanan dari kurir.', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
              ],
              if (_result != null && _result!.history.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Divider(height: 1, color: AppColors.border),
                const SizedBox(height: 10),
                // Oldest first, as the backend sends it: "Pesanan dibuat" at the top, the courier's latest step last.
                for (final event in _result!.history)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 4),
                          child: Icon(Icons.circle, size: 7, color: AppColors.purple),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(event.note, style: const TextStyle(fontSize: 12, color: AppColors.textPrimary)),
                              if (event.updatedAt != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(_formatTime(event.updatedAt), style: const TextStyle(fontSize: 11, color: AppColors.textFaint)),
                                ),
                              // The courier's photo (pickup / delivery proof); tap to enlarge.
                              for (final url in event.images)
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: GestureDetector(
                                    onTap: () => _openPhoto(context, url),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: Image.network(
                                        url,
                                        width: 160,
                                        height: 200,
                                        fit: BoxFit.cover,
                                        loadingBuilder: (_, child, progress) => progress == null
                                            ? child
                                            : const SizedBox(
                                                width: 160,
                                                height: 200,
                                                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                                              ),
                                        errorBuilder: (_, _, _) => const SizedBox(
                                          width: 160,
                                          height: 60,
                                          child: Center(child: Icon(Icons.broken_image_outlined, color: AppColors.textFaint)),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ] else if (widget.autoTrack)
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: Text('Nomor resi belum tersedia.', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
              ),
          ],
        ],
      ),
    );
  }
}

class _ActionArea extends StatelessWidget {
  final PhysicalOrder order;

  /// False when the shipment is already at the top of the page.
  final bool showShipment;
  final VoidCallback onCheckout;
  final int selectedRating;
  final TextEditingController ratingCommentController;
  final ValueChanged<int> onRatingChanged;
  final bool submittingRating;
  final VoidCallback onSubmitRating;
  final bool confirmingReceipt;
  final VoidCallback onConfirmReceipt;
  final bool cancelling;
  final VoidCallback onCancel;
  final String Function(int) rupiah;

  const _ActionArea({
    required this.order,
    required this.showShipment,
    required this.onCheckout,
    required this.selectedRating,
    required this.ratingCommentController,
    required this.onRatingChanged,
    required this.submittingRating,
    required this.onSubmitRating,
    required this.confirmingReceipt,
    required this.onConfirmReceipt,
    required this.cancelling,
    required this.onCancel,
    required this.rupiah,
  });

  Widget _cancelButton() {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Center(
        child: TextButton(
          onPressed: cancelling ? null : onCancel,
          child: Text(
            cancelling ? 'Membatalkan...' : 'Batalkan Pesanan',
            style: const TextStyle(color: Color(0xFFE0453A), fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }

  Widget _priceRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
          Text(value, style: TextStyle(fontSize: 13, color: valueColor ?? AppColors.textPrimary)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (order.isCancelled) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFE0453A).withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Row(
          children: [
            Icon(Icons.cancel_outlined, size: 20, color: Color(0xFFE0453A)),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                'Pesanan ini telah dibatalkan.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textPrimary, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      );
    }

    if (!order.isPriced || (order.awaitingMerchantConfirmation && !order.isPaid)) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _awaitingPriceBanner(
          order.awaitingMerchantConfirmation
              ? 'Toko sedang memeriksa berat cetak desainmu. Harga final dikonfirmasi toko, lalu kamu bisa membayar dari sini.'
              : 'Menunggu konfirmasi harga dari penjual. Halaman ini akan otomatis diperbarui.',
        ),
        _cancelButton(),
      ]);
    }
    return _buildPricedArea(context);
  }

  Widget _awaitingPriceBanner(String message) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.orange.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.orange.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          const Icon(Icons.hourglass_top_rounded, size: 20, color: AppColors.orange),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPricedArea(BuildContext context) {
    // A completed order is done — even an older one marked complete without
    // a recorded payment never goes back to checkout (it can be rated).
    if (!order.isPaid && !order.isCompleted) {
      final subtotalAmount = order.subtotalAmount;
      final discountAmount = order.discountAmount ?? 0;
      final ppn = order.ppn;
      final appFee = order.appFeeDue;
      final hasBreakdown = subtotalAmount != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                if (hasBreakdown) ...[
                  _priceRow('Harga Barang', rupiah(ppn.subtotal)),
                  if (order.editServiceTotal > 0) _priceRow('• termasuk Jasa Edit', rupiah(order.editServiceTotal)),
                  if (discountAmount > 0) _priceRow(order.tierDiscountLabel, '-${rupiah(ppn.discount)}', valueColor: const Color(0xFF1FAA59)),
                  if (order.discountIsPartial) const MembershipDiscountNote(),
                  if (order.serviceChargeAmount > 0) _priceRow(order.serviceChargeLabel, rupiah(order.serviceChargeAmount)),
                  if (appFee > 0) _priceRow('Biaya Jasa Aplikasi', rupiah(appFee)),
                  if (order.packingName != null)
                    _priceRow('Packing (${order.packingName})', order.packingFeeAmount == 0 ? 'Gratis' : rupiah(order.packingFeeAmount)),
                  if (order.promoDiscountAmount > 0)
                    _priceRow(
                      order.promoTitle != null ? 'Promo: ${order.promoTitle}' : 'Promo Petope',
                      '-${rupiah(order.promoDiscountAmount)}',
                      valueColor: const Color(0xFF1FAA59),
                    ),
                  const Divider(height: 20, color: AppColors.border),
                ],
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Total Pesanan', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
                    Text(
                      rupiah(order.payableItemAmount),
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          GradientButton(
            label: 'Lengkapi Pesanan',
            icon: Icons.arrow_forward_rounded,
            onPressed: onCheckout,
          ),
          _cancelButton(),
        ],
      );
    }

    final shipment = order.primaryShipment;
    final isCompleted = order.status?.isCompleted == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showShipment) ShipmentCard(shipment: shipment),
        // Service charge paid to the seller (PPN included) — also on the invoice.
        if (order.serviceChargeAmount > 0) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.receipt_long_outlined, size: 18, color: AppColors.purple),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${order.serviceChargeLabel} · termasuk PPN',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ),
                Text(rupiah(order.serviceChargeAmount), style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ],
        if (order.packingName != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.inventory_2_outlined, size: 18, color: AppColors.purple),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Packing: ${order.packingName}',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                  ),
                ),
                Text(
                  order.packingFeeAmount == 0 ? 'Gratis' : rupiah(order.packingFeeAmount),
                  style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ],
        // Courier: once Biteship says DELIVERED. Store pickup: once marked ready — pressed when collecting.
        if (!isCompleted && !order.isInReturn && !order.canConfirmReceipt) ...[
          const SizedBox(height: 10),
          Text(
            shipment?.isPickup == true
                ? 'Tombol Pesanan Diterima muncul setelah toko menandai pesanan siap diambil.'
                : 'Tombol Pesanan Diterima muncul setelah paket sampai.',
            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        ],
        if (!isCompleted && !order.isInReturn && order.canConfirmReceipt) ...[
          const SizedBox(height: 14),
          if (shipment?.isPickup == true) ...[
            const Text(
              'Pesanan siap diambil di toko. Tekan Pesanan Diterima setelah barang kamu ambil.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 8),
          ],
          GradientButton(
            label: confirmingReceipt ? 'Memproses...' : 'Pesanan Diterima',
            icon: Icons.check_circle_outline_rounded,
            onPressed: confirmingReceipt ? null : onConfirmReceipt,
          ),
          // Admin › Selesai Otomatis (dashboard/order-auto-complete); null while that's off.
          if (order.autoCompleteAt != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Barang sudah diterima? Transaksi akan selesai otomatis pada ${_autoCompleteDate(order.autoCompleteAt!)} jika kamu belum menekan Pesanan Diterima.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary, height: 1.35),
              ),
            ),
        ],
        // Only once the parcel has arrived (the backend decides: Biteship DELIVERED / pickup collected).
        if (order.canRate && order.rating == null) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Beri Penilaian', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                if (order.autoRatingAt != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Beri penilaian sebelum ${_autoCompleteDate(order.autoRatingAt!)}. Setelah itu sistem memberi penilaian otomatis.',
                    style: const TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (int i = 1; i <= 5; i++)
                      IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: () => onRatingChanged(i),
                        icon: Icon(
                          i <= selectedRating ? Icons.star_rounded : Icons.star_outline_rounded,
                          color: AppColors.orange,
                          size: 26,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: ratingCommentController,
                  maxLines: 3,
                  maxLength: 255,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'Tulis komentar tentang pesananmu (opsional)',
                    hintStyle: const TextStyle(fontSize: 13, color: AppColors.textFaint),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.purple),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                GradientButton(
                  label: submittingRating ? 'Mengirim...' : 'Kirim Penilaian',
                  height: 46,
                  onPressed: (selectedRating > 0 && !submittingRating) ? onSubmitRating : null,
                ),
              ],
            ),
          ),
        ] else if (order.rating != null) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              for (int i = 1; i <= 5; i++)
                Icon(i <= order.rating! ? Icons.star_rounded : Icons.star_outline_rounded, color: AppColors.orange, size: 20),
            ],
          ),
          if (order.ratingNotes?.trim().isNotEmpty == true) ...[
            const SizedBox(height: 6),
            Text(
              order.ratingNotes!.trim(),
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
          if (order.autoRated) ...[
            const SizedBox(height: 4),
            const Text(
              'Penilaian otomatis oleh sistem karena pesanan tidak dinilai dalam batas waktu.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textFaint),
            ),
          ],
        ],
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  final OrderStatusInfo status;
  final String? label;

  const _StatusPill({required this.status, this.label});

  @override
  Widget build(BuildContext context) {
    final color = _parseColor(status.colorCode) ?? AppColors.info;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(label ?? status.name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
    );
  }

  Color? _parseColor(String? hex) {
    if (hex == null || hex.isEmpty) return null;
    final cleaned = hex.replaceFirst('#', '');
    final value = int.tryParse(cleaned, radix: 16);
    if (value == null) return null;
    return Color(0xFF000000 | value);
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 40, color: AppColors.textFaint),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Coba lagi')),
          ],
        ),
      ),
    );
  }
}

/// "08 Nov 2026, 14.30" — the auto-complete deadline under "Pesanan Diterima".
String _autoCompleteDate(DateTime dt) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(dt.day)} ${months[dt.month - 1]} ${dt.year}, ${two(dt.hour)}.${two(dt.minute)}';
}

/// One line of the refund breakdown.
class _MoneyRow extends StatelessWidget {
  final String label;
  final String value;

  const _MoneyRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary))),
          const SizedBox(width: 8),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
        ],
      ),
    );
  }
}

/// The store appealed the return; Petope's admin reviews (and then decides).
class _AppealNote extends StatelessWidget {
  final ReturnAppealInfo a;

  const _AppealNote({required this.a});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AppColors.orangeDeep.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(a.statusLabel, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
          const SizedBox(height: 2),
          Text('Alasan toko: ${a.reason}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          if (a.decisionNote != null && a.decisionNote!.isNotEmpty)
            Text('Keputusan admin: ${a.decisionNote}', style: const TextStyle(fontSize: 12, color: AppColors.textPrimary)),
          if (a.pending)
            const Text(
              'Admin Petope akan meninjau foto dan keteranganmu, lalu memutuskan. Kamu akan diberi tahu hasilnya.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
            ),
        ],
      ),
    );
  }
}

/// "Lacak Resi Retur": the courier's journey of the parcel back (bottom sheet).
Future<void> _showReturnTracking(BuildContext context, String returnId) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ReturnTrackingSheet(returnId: returnId),
  );
}

class _ReturnTrackingSheet extends StatefulWidget {
  final String returnId;

  const _ReturnTrackingSheet({required this.returnId});

  @override
  State<_ReturnTrackingSheet> createState() => _ReturnTrackingSheetState();
}

class _ReturnTrackingSheetState extends State<_ReturnTrackingSheet> {
  ShipmentTrackingResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() => _error = null);
    try {
      final r = await OrderReturnService.tracking(token: token, returnId: widget.returnId);
      if (mounted) setState(() => _result = r);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Gagal memuat lacak resi retur.');
    }
  }

  String _time(DateTime? dt) {
    if (dt == null) return '';
    final t = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}-${two(t.month)}-${t.year} ${two(t.hour)}:${two(t.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Lacak Resi Retur', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
              const SizedBox(height: 10),
              if (_error != null) ...[
                Text(_error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFE0453A))),
                TextButton(onPressed: _load, child: const Text('Coba lagi')),
              ] else if (r == null)
                const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
              else ...[
                Text('Status: ${r.statusLabel ?? r.status}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                const SizedBox(height: 10),
                if (r.history.isEmpty)
                  const Text('Belum ada riwayat perjalanan dari kurir.', style: TextStyle(fontSize: 12, color: AppColors.textSecondary))
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final e in r.history)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(padding: EdgeInsets.only(top: 4), child: Icon(Icons.circle, size: 7, color: AppColors.purple)),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(e.note, style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary)),
                                      if (e.updatedAt != null)
                                        Text(_time(e.updatedAt), style: const TextStyle(fontSize: 11, color: AppColors.textFaint)),
                                      for (final url in e.images)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 6),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: Image.network(url, width: 140, height: 170, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The resi retur (Biteship) once the parcel is on its way: courier, resi,
/// status and the label.
class _ReturnShipmentLine extends StatelessWidget {
  final String returnId;
  final ReturnShipmentInfo s;
  final VoidCallback onLabel;

  const _ReturnShipmentLine({required this.returnId, required this.s, required this.onLabel});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Resi retur: ${s.courierLabel}${s.waybillId != null ? ' · ${s.waybillId}' : ''}',
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
        ),
        Text(
          '${s.statusLabel} · ongkir ${rupiahLabel(s.shippingCost)} dipotong dari dana',
          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
        Wrap(
          spacing: 12,
          children: [
            TextButton.icon(
              onPressed: () => _showReturnTracking(context, returnId),
              style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
              icon: const Icon(Icons.location_searching_rounded, size: 16),
              label: const Text('Lacak Resi Retur'),
            ),
            if (s.labelAvailable)
              TextButton.icon(
                onPressed: onLabel,
                style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                icon: const Icon(Icons.receipt_long_outlined, size: 16),
                label: const Text('Label Resi Retur'),
              ),
          ],
        ),
      ],
    );
  }
}

/// Approved return waiting for the parcel back: the store's address, the
/// deadline, who pays the shipping, and either the resi retur issued through
/// Petope ("Terbitkan Resi Retur", drop off at an agent) or the customer's own
/// courier ("Isi Resi Pengembalian").
class _ShipBackInfo extends StatelessWidget {
  final OrderReturnInfo r;
  final VoidCallback onShipBack;
  final VoidCallback onBookShipping;
  final VoidCallback onLabel;
  final String Function(DateTime) date;

  const _ShipBackInfo({required this.r, required this.onShipBack, required this.onBookShipping, required this.onLabel, required this.date});

  @override
  Widget build(BuildContext context) {
    final a = r.returnAddress;
    final s = r.returnShipment;
    final deadline = r.shipBackDeadline != null ? ' sebelum ${date(r.shipBackDeadline!)}' : '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Kirim balik barang ke toko', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
          const SizedBox(height: 6),
          if (a != null) ...[
            Text(a.name, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
            if (a.phone != null && a.phone!.isNotEmpty) Text(a.phone!, style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary)),
            Text(a.address, style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary)),
          ] else
            const Text('Alamat toko belum tersedia — hubungi toko lewat chat.', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
          const SizedBox(height: 8),
          if (s != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.courierLabel, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                  if (s.waybillId != null)
                    SelectableText('Resi: ${s.waybillId}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                  Text('${s.statusLabel} · ongkir ${rupiahLabel(s.shippingCost)} dipotong dari dana',
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.waybillId != null
                  ? 'Kemas barang dengan aman, tempel atau tunjukkan label resinya, lalu antar paket ke agen ${s.courierName} terdekat$deadline.'
                  : 'Nomor resi dari kurir sedang diproses. Muat ulang halaman ini beberapa saat lagi.',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            if (s.labelAvailable) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onLabel,
                  icon: const Icon(Icons.receipt_long_outlined, size: 18),
                  label: const Text('Lihat / Unduh Label Resi'),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.purple),
                ),
              ),
            ],
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _showReturnTracking(context, r.id),
                icon: const Icon(Icons.location_searching_rounded, size: 18),
                label: const Text('Lacak Resi Retur'),
              ),
            ),
          ] else ...[
            Text(
              r.canBookReturnShipping
                  ? 'Kirim balik barang$deadline. Tekan "Terbitkan Resi Retur" — kurir dipilih otomatis (termurah), lalu antar paket ke agennya. '
                      'Ongkir retur ditanggung pembeli dan dipotong dari dana pengembalian.'
                  : 'Kemas barang dengan aman, kirim lewat kurir pilihanmu (ongkir ditanggung pembeli)$deadline, lalu isi nomor resinya.',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 10),
            if (r.canBookReturnShipping) ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onBookShipping,
                  icon: const Icon(Icons.receipt_long_outlined, size: 18),
                  label: const Text('Terbitkan Resi Retur'),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.purple),
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onShipBack,
                  icon: const Icon(Icons.edit_note_rounded, size: 18),
                  label: const Text('Sudah kirim sendiri? Isi Resi'),
                ),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: onShipBack,
                  icon: const Icon(Icons.local_shipping_outlined, size: 18),
                  label: const Text('Isi Resi Pengembalian'),
                  style: FilledButton.styleFrom(backgroundColor: AppColors.purple),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Courier + resi of the parcel sent back. Pops true once saved.
class _ShipBackSheet extends StatefulWidget {
  final String token;
  final String returnId;

  const _ShipBackSheet({required this.token, required this.returnId});

  @override
  State<_ShipBackSheet> createState() => _ShipBackSheetState();
}

class _ShipBackSheetState extends State<_ShipBackSheet> {
  final _courier = TextEditingController();
  final _resi = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _courier.dispose();
    _resi.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final courier = _courier.text.trim();
    final resi = _resi.text.trim();
    if (courier.length < 2) return setState(() => _error = 'Isi nama kurir (misalnya JNE, J&T, SiCepat).');
    if (resi.length < 4) return setState(() => _error = 'Isi nomor resi pengiriman.');
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final message = await OrderReturnService.shipBack(token: widget.token, returnId: widget.returnId, courier: courier, trackingNumber: resi);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Gagal menyimpan resi. Coba lagi.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _decoration(String label, String hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: AppColors.surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Resi Pengembalian', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
          const SizedBox(height: 4),
          const Text(
            'Isi setelah paket diserahkan ke kurir. Toko akan mengonfirmasi saat barang sampai.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),
          TextField(controller: _courier, textCapitalization: TextCapitalization.characters, decoration: _decoration('Kurir', 'JNE, J&T, SiCepat, …')),
          const SizedBox(height: 10),
          TextField(controller: _resi, textCapitalization: TextCapitalization.characters, decoration: _decoration('Nomor resi', 'Contoh: JNE1234567890')),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(fontSize: 12.5, color: Color(0xFFE0453A), fontWeight: FontWeight.w600)),
          ],
          const SizedBox(height: 16),
          GradientButton(label: _saving ? 'Menyimpan...' : 'Simpan Resi', icon: Icons.check_rounded, onPressed: _saving ? null : _save),
        ],
      ),
    );
  }
}

/// Batal otomatis: the store still has to arrange shipping before the deadline.
class _AutoCancelNotice extends StatelessWidget {
  final OrderAutoCancelInfo info;
  const _AutoCancelNotice({required this.info});

  @override
  Widget build(BuildContext context) {
    const orange = Color(0xFFE8833A);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: orange.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: orange.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.timer_off_outlined, size: 18, color: orange),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              info.overdue
                  ? 'Toko belum mengatur pengiriman sampai batas waktunya. Pesanan ini segera dibatalkan otomatis dan dana kamu dikembalikan 100%.'
                  : 'Toko harus mengatur pengiriman sebelum ${_autoCompleteDate(info.deadlineAt)}. Jika tidak, pesanan dibatalkan otomatis dan dana kamu dikembalikan 100%.',
              style: const TextStyle(fontSize: 12.5, color: AppColors.textPrimary, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// A paid order that was cancelled: who cancelled it, why, and the 100% refund.
class _CancelRefundCard extends StatelessWidget {
  final OrderRefundInfo refund;
  const _CancelRefundCard({required this.refund});

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFE0453A);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: red.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: red.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cancel_outlined, size: 18, color: red),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  refund.sourceLabel,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
          if (refund.reason != null) ...[
            const SizedBox(height: 6),
            Text('Alasan: ${refund.reason}', style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary, height: 1.35)),
          ],
          const SizedBox(height: 10),
          _MoneyRow('Dana dikembalikan (100%)', rupiahLabel(refund.amount)),
          const SizedBox(height: 4),
          Row(
            children: [
              const Text('Status', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
              const Spacer(),
              Text(
                refund.statusLabel,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: refund.isRefunded ? const Color(0xFF2E9E5B) : const Color(0xFFE8833A),
                ),
              ),
            ],
          ),
          if (!refund.isRefunded) ...[
            const SizedBox(height: 8),
            const Text(
              'Dana sedang diproses untuk dikembalikan ke kamu lewat DOKU.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary, height: 1.35),
            ),
          ],
        ],
      ),
    );
  }
}

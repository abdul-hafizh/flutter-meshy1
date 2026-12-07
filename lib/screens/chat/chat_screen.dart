import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:provider/provider.dart';
import 'package:stream_chat_flutter/stream_chat_flutter.dart';

import '../../models/physical_order.dart';
import '../../providers/auth_controller.dart';
import '../../services/api_config.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/order_link_service.dart';
import '../../services/order_service.dart';
import '../../services/print_file_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/chat/link_attachment_builders.dart';
import '../../widgets/chat/print_file_sheet.dart';
import '../../widgets/chat/quote_card.dart';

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

/// The "Kirim Pesanan" header button (share an order link) is hidden for now;
/// set to true to bring it back.
const _kShowShareOrder = false;

/// Pushed as a normal route (unlike most of this app's tabs, which swap
/// content inline) since it's a focused, full-screen task with its own
/// header and message composer.
///
/// This mirrors `StreamChannelPage` (the package's own all-in-one channel
/// screen) by hand instead of using it directly, since that page doesn't
/// expose a way to add a header action button — needed here for "Kirim
/// Pesanan" (share an order link into the chat). It also registers custom
/// attachment builders so `PRODUCT_LINK`/`ORDER_LINK` messages (sent from
/// here or from [ProductDetailScreen]) render as tappable cards instead of
/// falling back to the SDK's generic "unsupported attachment" placeholder.
class ChatScreen extends StatefulWidget {
  final StreamChatClient client;
  final Channel channel;

  const ChatScreen({super.key, required this.client, required this.channel});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final FocusNode _focusNode = FocusNode();
  late final StreamMessageComposerController _messageComposerController = StreamMessageComposerController();
  bool _sendingOrderLink = false;
  bool _routingPrintFile = false;

  @override
  void initState() {
    super.initState();
    _messageComposerController.addListener(_routePrintFiles);
  }

  @override
  void dispose() {
    _messageComposerController.removeListener(_routePrintFiles);
    _focusNode.dispose();
    _messageComposerController.dispose();
    super.dispose();
  }

  void _reply(Message message) {
    _messageComposerController.quotedMessage = message;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
    });
  }

  void _editMessage(Message message) {
    _messageComposerController.editMessage(message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
    });
  }

  /// The other participant of this 1:1 chat — the merchant. Stream user ids
  /// are the backend's User.Id, the same id an order's Merchant carries.
  String? get _counterpartId {
    final myId = widget.client.state.currentUser?.id;
    final members = widget.channel.state?.members ?? const <Member>[];
    for (final m in members) {
      final id = m.userId ?? m.user?.id;
      if (id != null && id != myId) return id;
    }
    return null;
  }

  Future<void> _shareOrder() async {
    final order = await showModalBottomSheet<PhysicalOrder>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _OrderPickerSheet(merchantId: _counterpartId),
    );
    if (order == null || !mounted) return;

    final customerUserId = context.read<AuthController>().user?.id;

    setState(() => _sendingOrderLink = true);
    try {
      await OrderLinkService.send(widget.channel, order, customerUserId: customerUserId);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal mengirim link pesanan.')),
      );
    } finally {
      if (mounted) setState(() => _sendingOrderLink = false);
    }
  }

  Future<void> _sendPrintFile() async {
    final merchantId = _counterpartId;
    if (merchantId == null) return;
    await showPrintFileSheet(context, merchantId: merchantId);
  }

  static bool _isPrintFile(Attachment a) {
    final name = a.file?.name ?? a.title ?? '';
    final dot = name.lastIndexOf('.');
    return dot >= 0 && PrintFileService.allowedExtensions.contains(name.substring(dot + 1).toLowerCase());
  }

  /// A 3D file attached with the composer's own "+" picker goes through the
  /// same "Kirim File Siap Print" form as the header's upload button (bahan,
  /// jumlah, gambar referensi), so the seller gets the print-file card with
  /// its order button instead of a bare file message.
  void _routePrintFiles() {
    if (_routingPrintFile) return;
    final picked = _messageComposerController.attachments.where(_isPrintFile).toList();
    if (picked.isEmpty) return;
    _routingPrintFile = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      File? kept;
      try {
        final file = picked.first.file;
        final name = file?.name ?? 'model.stl';
        // Stream deletes its cached copy of an attachment when it leaves the
        // composer — move the file aside first, or the form's upload finds
        // nothing (PathNotFoundException).
        final path = file?.path;
        if (path != null) kept = await _keepPickedFile(path);
        for (final a in picked) {
          _messageComposerController.removeAttachmentById(a.id);
        }
        if (!mounted) return;
        final merchantId = _counterpartId;
        if (merchantId == null) return;
        if (picked.length > 1) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Kirim file siap print satu per satu. File pertama dibuka dulu.')),
          );
        }
        // From storage when there's a path (large files stay out of memory).
        final xfile = kept != null
            ? XFile(kept.path, name: name)
            : (file?.bytes != null ? XFile.fromData(file!.bytes!, name: name) : null);
        final size = file?.size ?? (xfile != null ? await xfile.length() : 0);
        if (!mounted) return;
        if (xfile == null) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('File tidak bisa dibaca. Coba lagi.')));
          return;
        }
        if (size > PrintFileService.maxBytes) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ukuran file terlalu besar.')));
          return;
        }
        await showPrintFileSheet(context, merchantId: merchantId, fileName: name, file: xfile, fileSize: size);
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('File tidak bisa dibaca. Coba lagi.')));
        }
      } finally {
        _routingPrintFile = false;
        // Our own copy: gone once the form is closed (sent or not).
        try {
          await kept?.delete();
        } catch (_) {}
      }
    });
  }

  /// Moves a composer attachment's cached file next to it under a new name, so
  /// Stream's clean-up on removal can't delete it (a copy if moving fails).
  static Future<File?> _keepPickedFile(String path) async {
    final src = File(path);
    if (!await src.exists()) return null;
    final target = '${src.parent.path}${Platform.pathSeparator}pf_${DateTime.now().millisecondsSinceEpoch}_'
        '${src.uri.pathSegments.last}';
    try {
      return await src.rename(target);
    } catch (_) {
      return src.copy(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appBar = StreamChannelHeader(
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: _sendPrintFile,
            tooltip: 'Kirim File Siap Print',
            icon: const Icon(Icons.upload_file_rounded),
          ),
          if (_kShowShareOrder)
            IconButton(
              onPressed: _sendingOrderLink ? null : _shareOrder,
              tooltip: 'Kirim Pesanan',
              icon: _sendingOrderLink
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.receipt_long_outlined),
            ),
        ],
      ),
    );

    final composer = StreamMessageComposer(
      focusNode: _focusNode,
      messageComposerController: _messageComposerController,
      onQuotedMessageCleared: _messageComposerController.clearQuotedMessage,
      enableVoiceRecording: true,
    );

    final typingIndicator = StreamTypingIndicator(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      style: context.streamTextTheme.captionDefault.copyWith(
        color: context.streamColorScheme.textSecondary,
      ),
    );

    return StreamChat(
      client: widget.client,
      configData: StreamChatConfigurationData(
        attachmentBuilders: const [
          ProductLinkAttachmentBuilder(),
          OrderLinkAttachmentBuilder(),
          PrintFileAttachmentBuilder(),
          QuoteAttachmentBuilder(),
        ],
      ),
      child: StreamChannel(
        channel: widget.channel,
        child: StreamScaffold(
          appBar: appBar,
          bottom: composer,
          appBarSurfaceStyle: StreamChannelHeader.resolveSurfaceStyle(context),
          bottomSurfaceStyle: StreamMessageComposer.resolveSurfaceStyle(context),
          body: Stack(
            children: [
              StreamMessageListView(
                onEditMessageTap: _editMessage,
                onReplyTap: _reply,
                threadBuilder: (_, parentMessage) => StreamThreadPage(parent: parentMessage!),
                enableSafeArea: true,
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(top: false, child: typingIndicator),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet listing the customer's own priced orders with the merchant
/// of this chat — orders placed with other merchants are left out so one
/// can't be shared into the wrong conversation. The merchant-side
/// equivalent (picking one of THEIR OWN orders/products) lives in the
/// Next.js dashboard, since this Flutter app has no merchant role.
class _OrderPickerSheet extends StatefulWidget {
  /// Null when the chat's merchant can't be determined — then nothing is offered.
  final String? merchantId;

  const _OrderPickerSheet({required this.merchantId});

  @override
  State<_OrderPickerSheet> createState() => _OrderPickerSheetState();
}

class _OrderPickerSheetState extends State<_OrderPickerSheet> {
  bool _loading = true;
  List<PhysicalOrder> _orders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = context.read<AuthController>().token;
    final merchantId = widget.merchantId?.toLowerCase();
    if (token == null || merchantId == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final orders = await OrderService.listMine(token: token);
      if (!mounted) return;
      setState(() => _orders = orders
          .where((o) => o.isPriced && !o.awaitingMerchantConfirmation && o.merchant?.id.toLowerCase() == merchantId)
          .toList());
    } catch (_) {
      // Best-effort — the sheet just shows an empty state below.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Row(
                children: [
                  Text(
                    'Pilih Pesanan',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                  ),
                ],
              ),
            ),
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : _orders.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Center(
                            child: Text(
                              'Belum ada pesanan dengan penjual ini.',
                              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                          itemCount: _orders.length,
                          separatorBuilder: (context, i) => const SizedBox(height: 10),
                          itemBuilder: (context, i) {
                            final order = _orders[i];
                            return _OrderOption(
                              order: order,
                              onTap: () => Navigator.of(context).pop(order),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderOption extends StatelessWidget {
  final PhysicalOrder order;
  final VoidCallback onTap;

  const _OrderOption({required this.order, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final totalAmount = order.totalAmount;
    final display = order.display(customerUserId: context.read<AuthController>().user?.id);
    final imageUrl = display.imageUrl;
    final orderLine = [
      '#${order.orderNumber ?? order.id}',
      if (totalAmount != null) _rupiah(totalAmount),
    ].join(' · ');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.surfaceMuted,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: imageUrl != null
                    ? Image.network(
                        ApiConfig.assetUrl(imageUrl),
                        width: 52,
                        height: 52,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => _OrderThumbFallback(kind: display.kind),
                      )
                    : _OrderThumbFallback(kind: display.kind),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      display.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      orderLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown when an order has no picture (custom/manual orders) or it fails to load.
class _OrderThumbFallback extends StatelessWidget {
  final OrderKind kind;

  const _OrderThumbFallback({required this.kind});

  @override
  Widget build(BuildContext context) {
    final icon = switch (kind) {
      OrderKind.product => Icons.inventory_2_rounded,
      OrderKind.aiDesign => Icons.view_in_ar_rounded,
      OrderKind.custom => Icons.receipt_long_rounded,
    };
    return Container(
      width: 52,
      height: 52,
      decoration: const BoxDecoration(gradient: AppColors.brandGradientSoft),
      child: Icon(icon, size: 22, color: AppColors.purple),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:stream_chat_flutter/stream_chat_flutter.dart';

import '../models/product.dart';
import '../providers/auth_controller.dart';
import '../providers/cart_controller.dart';
import '../providers/chat_controller.dart';
import '../services/auth_service.dart' show ApiException;
import '../services/api_config.dart';
import '../services/cart_service.dart';
import '../services/location_gate.dart';
import '../services/chat_service.dart';
import '../theme/app_theme.dart';
import '../widgets/cart_icon_button.dart';
import '../widgets/store_status.dart';
import '../widgets/store_presence.dart';
import '../widgets/gradient_button.dart';
import 'chat/chat_screen.dart';
import 'cart/cart_checkout_screen.dart';

/// Product photo, seller, price, description and a quantity stepper — "Beli
/// Sekarang" creates an already-priced order via [OrderService.createFromProduct]
/// and hands off straight to the existing [CheckoutScreen], skipping the
/// prompt/chat flow entirely.
class ProductDetailScreen extends StatefulWidget {
  final Product product;

  const ProductDetailScreen({super.key, required this.product});

  @override
  State<ProductDetailScreen> createState() => _ProductDetailScreenState();
}

class _ProductDetailScreenState extends State<ProductDetailScreen> {
  int _quantity = 1;
  bool _buying = false;
  bool _addingToCart = false;
  bool _openingChat = false;

  Future<void> _chatWithSeller() async {
    final sellerId = widget.product.sellerId;
    if (sellerId == null || sellerId.isEmpty) return;
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() => _openingChat = true);
    try {
      final client = await context.read<ChatController>().ensureConnected(token);
      final info = await ChatService.createOrGetChannel(token: token, merchantId: sellerId);
      final channel = client.channel(info.channelType, id: info.channelId);
      if (channel.state == null) await channel.watch();
      final product = widget.product;
      // Avoid re-spamming the same product link every time the customer
      // reopens this chat (e.g. just to check for a reply).
      final alreadyShared = (channel.state?.messages ?? const []).any(
        (m) => m.attachments.any((a) => a.type == 'PRODUCT_LINK' && a.extraData['productId'] == product.id),
      );
      if (!alreadyShared) {
        await channel.sendMessage(
          Message(
            text: '🔗 Produk: ${product.productName}',
            attachments: [
              Attachment(
                type: 'PRODUCT_LINK',
                uploadState: const UploadState.success(),
                extraData: {
                  'productId': product.id,
                  'productName': product.productName,
                  'thumbnailPath': product.thumbnailPath,
                  'price': product.price,
                },
              ),
            ],
          ),
        );
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ChatScreen(client: client, channel: channel)),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal membuka chat. Coba lagi.')),
      );
    } finally {
      if (mounted) setState(() => _openingChat = false);
    }
  }

  Future<void> _buyNow() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    if (!await LocationGate.ensureEnabled(context) || !mounted) return;
    setState(() => _buying = true);
    try {
      // Every purchase goes through the cart: put this product in with the
      // chosen quantity, then check out just that line (shipping + payment).
      final added = await CartService.add(
        token: token,
        productId: widget.product.id,
        quantity: _quantity,
        replace: true,
      );
      if (!mounted) return;
      final cart = context.read<CartController>();
      cart.setCount(added.count);
      final itemId = added.itemId;
      if (itemId == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => CartCheckoutScreen(cartItemIds: [itemId])),
      );
      if (mounted) cart.refresh(token);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _buying = false);
    }
  }

  Future<void> _addToCart() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() => _addingToCart = true);
    try {
      final result = await CartService.add(token: token, productId: widget.product.id, quantity: _quantity);
      if (!mounted) return;
      context.read<CartController>().setCount(result.count);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _addingToCart = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final hasSeller = product.sellerId != null && product.sellerId!.isNotEmpty;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Detail Produk'),
        actions: [
          if (hasSeller)
            IconButton(
              onPressed: _openingChat ? null : _chatWithSeller,
              icon: _openingChat
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chat_bubble_outline_rounded),
              tooltip: 'Chat Penjual',
            ),
          const Padding(
            padding: EdgeInsets.only(right: 12, left: 4),
            child: Center(child: CartIconButton()),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            _ProductGallery(
              paths: product.images.isNotEmpty
                  ? product.images
                  : [if (product.thumbnailPath != null && product.thumbnailPath!.isNotEmpty) product.thumbnailPath!],
            ),
            const SizedBox(height: 18),
            Text(
              product.productName,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                StoreAvatar(merchantId: product.sellerId ?? '', avatar: product.sellerAvatar, radius: 12),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: product.sellerId == null ? null : () => openStoreProfile(context, product.sellerId!),
                    child: Text(
                      product.sellerName ?? 'Toko',
                      style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
                    ),
                  ),
                ),
              ],
            ),
            if (product.sellerId != null) ...[
              const SizedBox(height: 4),
              StorePresenceLine(merchantId: product.sellerId!),
            ],
            if (product.sellerStatus?.configured == true) ...[
              const SizedBox(height: 4),
              StoreStatusLine(status: product.sellerStatus),
            ],
            const SizedBox(height: 14),
            Text(
              product.priceLabel,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.orangeDeep),
            ),
            const SizedBox(height: 4),
            Text(
              product.inStock ? 'Stok tersedia: ${product.stock}' : 'Stok habis',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: product.inStock ? AppColors.success : Colors.redAccent,
              ),
            ),
            if (product.description != null && product.description!.trim().isNotEmpty) ...[
              const SizedBox(height: 18),
              const Text(
                'Deskripsi',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              const SizedBox(height: 8),
              Text(
                product.description!,
                style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary, height: 1.5),
              ),
            ],
            const SizedBox(height: 22),
            if (product.inStock && product.sellerStatus?.isClosed == true) ...[
              ClosedStoreNotice(status: product.sellerStatus),
              const SizedBox(height: 14),
            ],
            if (product.inStock) ...[
              Row(
                children: [
                  const Text(
                    'Jumlah',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  const Spacer(),
                  _QuantityStepper(
                    quantity: _quantity,
                    max: product.stock,
                    onChanged: (v) => setState(() => _quantity = v),
                  ),
                ],
              ),
              const SizedBox(height: 18),
            ],
            if (product.inStock) ...[
              OutlinedButton.icon(
                onPressed: _addingToCart || _buying ? null : _addToCart,
                icon: _addingToCart
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_shopping_cart_rounded),
                label: const Text('Tambah ke Keranjang', style: TextStyle(fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.purple,
                  side: const BorderSide(color: AppColors.purple, width: 1.4),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  minimumSize: const Size(double.infinity, 0),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                ),
              ),
              const SizedBox(height: 10),
            ],
            GradientButton(
              label: _buying
                  ? 'Memproses...'
                  : (product.inStock ? 'Beli Sekarang' : 'Stok Habis'),
              icon: Icons.shopping_bag_outlined,
              onPressed: product.inStock && !_buying && !_addingToCart ? _buyNow : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Square photo carousel: swipe between photos, dots + "2/5", tap to view full screen.
class _ProductGallery extends StatefulWidget {
  final List<String> paths;

  const _ProductGallery({required this.paths});

  @override
  State<_ProductGallery> createState() => _ProductGalleryState();
}

class _ProductGalleryState extends State<_ProductGallery> {
  final PageController _controller = PageController();
  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _openViewer(int start) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _PhotoViewer(paths: widget.paths, initial: start),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final paths = widget.paths;
    if (paths.isEmpty) {
      return AspectRatio(
        aspectRatio: 1,
        child: ClipRRect(borderRadius: BorderRadius.circular(22), child: const _DetailThumbFallback()),
      );
    }
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              children: [
                PageView.builder(
                  controller: _controller,
                  itemCount: paths.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (context, i) => GestureDetector(
                    onTap: () => _openViewer(i),
                    child: Image.network(
                      ApiConfig.assetUrl(paths[i]),
                      fit: BoxFit.cover,
                      width: double.infinity,
                      height: double.infinity,
                      errorBuilder: (_, _, _) => const _DetailThumbFallback(),
                    ),
                  ),
                ),
                if (paths.length > 1)
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                      child: Text(
                        '${_index + 1}/${paths.length}',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (paths.length > 1) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: paths.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => GestureDetector(
                onTap: () => _controller.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 54,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: i == _index ? AppColors.purple : AppColors.border, width: i == _index ? 2 : 1),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(
                      ApiConfig.assetUrl(paths[i]),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const _DetailThumbFallback(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Full-screen photos: swipe, pinch to zoom.
class _PhotoViewer extends StatefulWidget {
  final List<String> paths;
  final int initial;

  const _PhotoViewer({required this.paths, required this.initial});

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final PageController _controller = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: widget.paths.length > 1 ? Text('${_index + 1}/${widget.paths.length}') : null,
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.paths.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) => InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Center(
            child: Image.network(
              ApiConfig.assetUrl(widget.paths[i]),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailThumbFallback extends StatelessWidget {
  const _DetailThumbFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(gradient: AppColors.brandGradientSoft),
      child: Center(
        child: ShaderMask(
          shaderCallback: (rect) => AppColors.brandGradient.createShader(rect),
          child: const Icon(Icons.view_in_ar_rounded, size: 64, color: Colors.white),
        ),
      ),
    );
  }
}

class _QuantityStepper extends StatelessWidget {
  final int quantity;
  final int max;
  final ValueChanged<int> onChanged;

  const _QuantityStepper({required this.quantity, required this.max, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: const Icon(Icons.remove_rounded, size: 18),
            color: AppColors.textSecondary,
            onPressed: quantity > 1 ? () => onChanged(quantity - 1) : null,
          ),
          Text(
            '$quantity',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          IconButton(
            icon: const Icon(Icons.add_rounded, size: 18),
            color: AppColors.textSecondary,
            onPressed: quantity < max ? () => onChanged(quantity + 1) : null,
          ),
        ],
      ),
    );
  }
}

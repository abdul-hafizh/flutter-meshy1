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
import '../services/product_service.dart';
import '../services/product_share_service.dart';
import '../services/chat_service.dart';
import '../services/tax_config.dart';
import '../theme/app_theme.dart';
import '../widgets/buy_action_bar.dart';
import '../widgets/cart_icon_button.dart';
import '../widgets/checkout/shipping_widgets.dart' show rupiahLabel;
import '../widgets/product_video.dart';
import '../widgets/store_status.dart';
import '../widgets/store_presence.dart';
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
  bool _sharing = false;

  /// The photo in view in the gallery — the one that gets shared (null = the main one).
  String? _photoInView;

  /// The product as loaded here (lists don't carry its variants).
  late Product _product = widget.product;
  bool _loadingDetail = false;

  /// The variant picked; required when the product has variants.
  ProductVariant? _variant;

  bool get _needsVariant => _product.hasVariants || _product.variants.isNotEmpty;

  /// Stock of what would be bought: the picked variant, else the product.
  int get _stock => _variant?.stock ?? _product.stock;

  bool get _inStock => _needsVariant
      ? (_product.variants.isEmpty ? _product.stock > 0 : _product.variants.any((v) => v.available))
      : _product.inStock;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() => _loadingDetail = true);
    try {
      final fresh = await ProductService.getById(token: token, productId: widget.product.id);
      if (!mounted) return;
      setState(() {
        _product = fresh;
        // Only one variant to choose from: pick it.
        final buyable = fresh.variants.where((v) => v.available).toList();
        if (fresh.variants.length == 1 && buyable.length == 1) _variant = buyable.first;
      });
    } catch (_) {
      // Keep what the list gave; buying still checks with the server.
    } finally {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  void _pickVariant(ProductVariant v) {
    setState(() {
      _variant = _variant?.id == v.id ? null : v;
      final max = _variant?.stock ?? _product.stock;
      if (max > 0 && _quantity > max) _quantity = max;
      if (_quantity < 1) _quantity = 1;
    });
  }

  /// True when a variant must be picked first (and says so).
  bool _variantMissing() {
    if (!_needsVariant || _variant != null) return false;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_loadingDetail ? 'Memuat varian produk, tunggu sebentar...' : 'Pilih varian produk terlebih dahulu.')),
    );
    return true;
  }

  /// [button]: the share button's own context, for its place on screen.
  Future<void> _share(BuildContext button) async {
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final photos = _product.images;
    final photo = photos.contains(_photoInView) ? _photoInView : (photos.isNotEmpty ? photos.first : _product.thumbnailPath);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sharing = true);
    try {
      final complete = await ProductShareService.share(
        _product,
        variant: _variant,
        photoPath: photo?.isNotEmpty == true ? photo : null,
        origin: origin,
      );
      if (!complete) messenger.showSnackBar(const SnackBar(content: Text('Foto produk gagal dimuat, jadi hanya teksnya yang dibagikan.')));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text('Gagal membagikan produk. Coba lagi.')));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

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
    if (_variantMissing()) return;
    if (!await LocationGate.ensureEnabled(context) || !mounted) return;
    setState(() => _buying = true);
    try {
      // Every purchase goes through the cart: put this product in with the
      // chosen quantity, then check out just that line (shipping + payment).
      final added = await CartService.add(
        token: token,
        productId: widget.product.id,
        variantId: _variant?.id,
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
    if (_variantMissing()) return;
    setState(() => _addingToCart = true);
    try {
      final result = await CartService.add(token: token, productId: widget.product.id, variantId: _variant?.id, quantity: _quantity);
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
    final product = _product;
    final hasSeller = product.sellerId != null && product.sellerId!.isNotEmpty;
    final inStock = _inStock;
    // Price of what would be bought: the picked variant, else the product ("mulai …" with variants).
    final unitPrice = _variant?.price ?? (_needsVariant ? null : product.price);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Detail Produk'),
        actions: [
          Builder(
            builder: (button) => IconButton(
              tooltip: 'Bagikan',
              onPressed: _sharing ? null : () => _share(button),
              icon: _sharing
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.share_rounded),
            ),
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
              video: product.videoPath,
              // A variant's own photo comes to the front when it's picked.
              focus: _variant?.imagePath,
              onPhotoShown: (path) => _photoInView = path,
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
              _variant?.priceLabel ?? product.priceLabel,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.orangeDeep),
            ),
            const SizedBox(height: 4),
            Text(
              !inStock
                  ? 'Stok habis'
                  : _variant != null
                      ? 'Stok ${_variant!.name}: ${_variant!.stock}'
                      : 'Stok tersedia: ${product.stock}',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: inStock ? AppColors.success : Colors.redAccent,
              ),
            ),
            if (product.variants.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(
                _variant == null ? 'Pilih Varian' : 'Varian: ${_variant!.name}',
                style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final v in product.variants)
                    ChoiceChip(
                      label: Text(v.available ? v.name : '${v.name} (habis)'),
                      selected: _variant?.id == v.id,
                      onSelected: v.available ? (_) => _pickVariant(v) : null,
                      selectedColor: AppColors.purple.withValues(alpha: 0.14),
                      labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: _variant?.id == v.id ? FontWeight.w700 : FontWeight.w500,
                        color: v.available ? AppColors.textPrimary : AppColors.textFaint,
                      ),
                      side: BorderSide(color: _variant?.id == v.id ? AppColors.purple : AppColors.border),
                    ),
                ],
              ),
            ] else if (_needsVariant && _loadingDetail) ...[
              const SizedBox(height: 18),
              const LinearProgressIndicator(minHeight: 2),
            ],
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
            if (inStock && product.sellerStatus?.isClosed == true) ...[
              ClosedStoreNotice(status: product.sellerStatus),
              const SizedBox(height: 14),
            ],
            if (inStock) ...[
              Row(
                children: [
                  const Text(
                    'Jumlah',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                  ),
                  const Spacer(),
                  _QuantityStepper(
                    quantity: _quantity,
                    max: _stock,
                    onChanged: (v) => setState(() => _quantity = v),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      bottomNavigationBar: BuyActionBar(
        sticky: true,
        onChat: hasSeller ? _chatWithSeller : null,
        chatting: _openingChat,
        onAddToCart: inStock ? _addToCart : null,
        addingToCart: _addingToCart,
        onBuy: inStock ? _buyNow : null,
        buying: _buying,
        buyLabel: inStock ? 'Beli Sekarang' : 'Stok Habis',
        // Same rounding as the cart: PPN on the line total. No total until a variant is picked.
        priceLabel: inStock && unitPrice != null ? rupiahLabel(TaxConfig.withPpn(unitPrice * _quantity)) : null,
      ),
    );
  }
}

/// Square photo carousel: swipe between photos, dots + "2/5", tap to view full screen.
/// The product's video, if any, comes right after the main photo.
class _ProductGallery extends StatefulWidget {
  final List<String> paths;
  final String? video;

  /// Photo to bring to the front (the picked variant's), if it's one of [paths].
  final String? focus;

  /// The photo swiped to (not called for the video).
  final ValueChanged<String>? onPhotoShown;

  const _ProductGallery({required this.paths, this.video, this.focus, this.onPhotoShown});

  @override
  State<_ProductGallery> createState() => _ProductGalleryState();
}

class _ProductGalleryState extends State<_ProductGallery> {
  final PageController _controller = PageController();
  int _index = 0;

  /// The pages in order: photo paths, and null for the video.
  List<String?> get _pages => [
        ...widget.paths.take(1),
        if (widget.video != null) null,
        ...widget.paths.skip(1),
      ];

  Widget _photo(String path) => Image.network(
        ApiConfig.assetUrl(path),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, _, _) => const _DetailThumbFallback(),
      );

  /// Stands in for the video until it plays.
  Widget get _poster => widget.paths.isEmpty ? const _DetailThumbFallback() : _photo(widget.paths.first);

  @override
  void didUpdateWidget(covariant _ProductGallery old) {
    super.didUpdateWidget(old);
    final i = widget.focus == null ? -1 : _pages.indexOf(widget.focus);
    if (widget.focus != old.focus && i >= 0 && _controller.hasClients) {
      _controller.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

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
    final pages = _pages;
    if (pages.isEmpty) {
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
                  itemCount: pages.length,
                  onPageChanged: (i) {
                    setState(() => _index = i);
                    final path = pages[i];
                    if (path != null) widget.onPhotoShown?.call(path);
                  },
                  itemBuilder: (context, i) {
                    final path = pages[i];
                    if (path == null) return ProductVideo(key: ValueKey(widget.video), path: widget.video!, poster: _poster);
                    return GestureDetector(
                      onTap: () => _openViewer(widget.paths.indexOf(path)),
                      child: _photo(path),
                    );
                  },
                ),
                if (pages.length > 1)
                  Positioned(
                    right: 12,
                    // The video has its controls at the bottom.
                    top: _index < pages.length && pages[_index] == null ? 12 : null,
                    bottom: _index < pages.length && pages[_index] == null ? null : 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                      child: Text(
                        '${_index + 1}/${pages.length}',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (pages.length > 1) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: pages.length,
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
                    child: pages[i] == null ? ProductVideoThumb(poster: _poster) : _photo(pages[i]!),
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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/product.dart';
import '../providers/auth_controller.dart';
import '../providers/chat_controller.dart';
import '../services/auth_service.dart' show ApiException;
import '../services/product_service.dart';
import '../services/promotion_service.dart';
import '../theme/app_theme.dart';
import '../widgets/cart_icon_button.dart';
import '../widgets/home/all_stores_section.dart';
import '../widgets/home/beta_notice.dart';
import '../widgets/home/delivery_address_bar.dart';
import '../widgets/home/nearby_stores_section.dart';
import '../widgets/home/promo_popup.dart';
import '../widgets/home/start_options.dart';
import '../widgets/product_card.dart';
import '../widgets/section_header.dart';
import '../widgets/token_balance_badge.dart';
import '../config/features.dart';
import 'buy_tokens_screen.dart';
import 'chat/chat_list_screen.dart';
import 'product_detail_screen.dart';
import 'product_search_screen.dart';

class HomeScreen extends StatefulWidget {
  final VoidCallback onCreateTap;
  final VoidCallback onSeeAllTap;

  const HomeScreen({super.key, required this.onCreateTap, required this.onSeeAllTap});

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> {
  /// Called when the Home tab is opened again — refreshes "Produk Siap Checkout" and "Semua Toko".
  Future<void> reload() async {
    _startKey.currentState?.reload();
    _storesKey.currentState?.reload();
    await _loadProducts();
  }

  List<Product>? _readyProducts;
  final _startKey = GlobalKey<StartOptionsState>();
  final _storesKey = GlobalKey<AllStoresSectionState>();
  final _scrollController = ScrollController();
  bool _loadingProducts = true;
  String? _loadError;

  /// The promo pop-up shows once per app launch (not on every return to Home).
  static bool _promoShown = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  // Near the bottom: the next stores of "Semua Toko".
  void _onScroll() {
    if (_scrollController.position.extentAfter < 300) _storesKey.currentState?.showMore();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_readyProducts == null) _loadProducts();
    if (!_promoShown) _showPromos();
  }

  Future<void> _showPromos() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    _promoShown = true;
    try {
      final promos = await PromotionService.active(token: token);
      if (!mounted || promos.isEmpty) return;
      await showPromoPopup(context, promos);
    } on ApiException {
      // No pop-up this time.
    }
  }

  Future<void> _loadProducts() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() {
      _loadingProducts = true;
      _loadError = null;
    });
    try {
      final page = await ProductService.listProducts(token: token, isPublished: true, limit: 20);
      if (!mounted) return;
      setState(() {
        _readyProducts = page.items.where((p) => p.inStock).take(6).toList();
        _loadingProducts = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingProducts = false;
        _loadError = e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthController>().user;
    final firstName = (user?.fullName.isNotEmpty ?? false) ? user!.fullName.split(' ').first : 'Creator';

    return SafeArea(
      bottom: false,
      // Not a ListView: it would drop sections scrolled out of view, and they
      // would reload (and jump) when scrolling back up from "Semua Toko".
      child: SingleChildScrollView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // A long name is cut off rather than pushing the buttons out.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Selamat datang,',
                        style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
                      ),
                      Text(
                        firstName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Row(
                  children: [
                    TokenBalanceBadge(
                      credits: user?.credits ?? 0,
                      onTap: kTokenPurchaseEnabled
                          ? () => Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => const BuyTokensScreen()),
                              )
                          : null,
                    ),
                    const SizedBox(width: 10),
                    GestureDetector(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ChatListScreen()),
                      ),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: const BoxDecoration(
                              gradient: AppColors.brandGradient,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.chat_bubble_outline_rounded,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                          // Unread chat messages, kept live by ChatController.
                          Positioned(
                            right: -4,
                            top: -4,
                            child: Selector<ChatController, int>(
                              selector: (_, c) => c.totalUnread,
                              builder: (_, unread, _) => unread <= 0
                                  ? const SizedBox.shrink()
                                  : Container(
                                      constraints: const BoxConstraints(minWidth: 18),
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFE0453A),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: Colors.white, width: 1.5),
                                      ),
                                      child: Text(
                                        unread > 99 ? '99+' : '$unread',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white),
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    const CartIconButton(),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (kShowBetaNotice) const BetaNotice(),
            // Search across ready-to-buy products only (opens the search page).
            Material(
              color: AppColors.surfaceMuted,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ProductSearchScreen()),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.search_rounded, size: 20, color: AppColors.textFaint),
                      SizedBox(width: 10),
                      Text('Cari di Petope', style: TextStyle(fontSize: 14, color: AppColors.textFaint)),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const DeliveryAddressBar(),
            const SizedBox(height: 18),
            // Ways to order (cards from Master Kategori Produk): market, AI prompt, or a ready-to-print file via a store's chat.
            StartOptions(key: _startKey, onReadyMade: widget.onSeeAllTap, onPrompt: widget.onCreateTap),
            const SizedBox(height: 26),
            const NearbyStoresSection(),
            const SizedBox(height: 26),
            SectionHeader(title: 'Produk Siap Checkout', actionLabel: 'Lihat Semua', onAction: widget.onSeeAllTap),
            const SizedBox(height: 12),
            if (_loadingProducts)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_loadError != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Gagal memuat produk: $_loadError',
                        style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
                      ),
                    ),
                    TextButton(onPressed: _loadProducts, child: const Text('Coba lagi')),
                  ],
                ),
              )
            else if (_readyProducts == null || _readyProducts!.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'Belum ada produk siap checkout dari toko.',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
              )
            else
              for (final p in _readyProducts!) ...[
                TrendingProductTile(
                  product: p,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => ProductDetailScreen(product: p)),
                  ),
                ),
                if (p != _readyProducts!.last) const SizedBox(height: 10),
              ],
            const SizedBox(height: 26),
            // Last on the page: it keeps growing while scrolling.
            AllStoresSection(key: _storesKey),
          ],
        ),
      ),
    );
  }
}


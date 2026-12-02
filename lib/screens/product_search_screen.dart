import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/product.dart';
import '../providers/auth_controller.dart';
import '../services/auth_service.dart' show ApiException;
import '../services/product_service.dart';
import '../theme/app_theme.dart';
import '../widgets/product_card.dart';
import 'product_detail_screen.dart';

/// "Cari di Petope" — search across ready-to-buy products (produk jadi) only.
/// By default it is a plain text search; sorting by price and a minimum
/// star rating are optional filters.
class ProductSearchScreen extends StatefulWidget {
  const ProductSearchScreen({super.key});

  @override
  State<ProductSearchScreen> createState() => _ProductSearchScreenState();
}

enum _Sort { relevant, priceLow, priceHigh }

extension on _Sort {
  String get label => switch (this) {
        _Sort.relevant => 'Paling sesuai',
        _Sort.priceLow => 'Harga terendah',
        _Sort.priceHigh => 'Harga tertinggi',
      };

  String? get param => switch (this) {
        _Sort.relevant => null,
        _Sort.priceLow => 'price_asc',
        _Sort.priceHigh => 'price_desc',
      };
}

class _ProductSearchScreenState extends State<ProductSearchScreen> {
  static const _pageSize = 20;

  final _controller = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;

  _Sort _sort = _Sort.relevant;
  int? _minRating;

  List<Product>? _products;
  int _page = 1;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;

  /// Ignores answers to searches the user has already typed past.
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _search());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _controller.dispose();
    super.dispose();
  }

  String? get _token => context.read<AuthController>().token;

  Future<ProductPage> _fetch(String token, int page) => ProductService.listProducts(
        token: token,
        isPublished: true,
        search: _controller.text,
        sort: _sort.param,
        minRating: _minRating,
        page: page,
        limit: _pageSize,
      );

  Future<void> _search() async {
    final token = _token;
    if (token == null) return;
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await _fetch(token, 1);
      if (!mounted || id != _requestId) return;
      setState(() {
        _products = result.items;
        _page = 1;
        _hasMore = result.hasMore;
        _loading = false;
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } on ApiException catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final token = _token;
    if (token == null) return;
    final id = _requestId;
    setState(() => _loadingMore = true);
    try {
      final result = await _fetch(token, _page + 1);
      if (!mounted || id != _requestId) return;
      setState(() {
        _products = [...?_products, ...result.items];
        _page += 1;
        _hasMore = result.hasMore;
      });
    } on ApiException catch (_) {
      // The scroll listener simply tries again.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _onScroll() {
    if (!_hasMore || _loading || _loadingMore) return;
    if (_scroll.position.pixels < _scroll.position.maxScrollExtent - 300) return;
    _loadMore();
  }

  void _onChanged(String _) {
    setState(() {}); // shows / hides the clear button
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _search);
  }

  void _submit(String _) {
    _debounce?.cancel();
    _search();
  }

  Future<void> _pickSort() async {
    final picked = await _showOptions<_Sort>(
      title: 'Urutkan',
      current: _sort,
      options: [for (final s in _Sort.values) (value: s, label: s.label, stars: null)],
    );
    if (picked == null || picked.value == _sort) return;
    setState(() => _sort = picked.value!);
    _search();
  }

  Future<void> _pickRating() async {
    final picked = await _showOptions<int>(
      title: 'Rating',
      current: _minRating,
      options: [
        (value: null, label: 'Semua rating', stars: null),
        (value: 5, label: '5', stars: 5),
        for (final r in [4, 3, 2, 1]) (value: r, label: '$r ke atas', stars: r),
      ],
    );
    if (picked == null || picked.value == _minRating) return;
    setState(() => _minRating = picked.value);
    _search();
  }

  void _resetFilters() {
    setState(() {
      _sort = _Sort.relevant;
      _minRating = null;
    });
    _search();
  }

  /// A small bottom sheet of choices; returns the chosen one (null = dismissed).
  Future<({T? value})?> _showOptions<T>({
    required String title,
    required T? current,
    required List<({T? value, String label, int? stars})> options,
  }) {
    return showModalBottomSheet<({T? value})>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(color: AppColors.border, borderRadius: BorderRadius.circular(4)),
                ),
              ),
              const SizedBox(height: 14),
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
              const SizedBox(height: 6),
              for (final o in options)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.of(ctx).pop((value: o.value)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                    child: Row(
                      children: [
                        if (o.stars != null) ...[
                          const Icon(Icons.star_rounded, size: 18, color: Color(0xFFFFB400)),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            o.label,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: o.value == current ? FontWeight.w700 : FontWeight.w500,
                              color: o.value == current ? AppColors.purple : AppColors.textPrimary,
                            ),
                          ),
                        ),
                        if (o.value == current) const Icon(Icons.check_rounded, size: 20, color: AppColors.purple),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _sort != _Sort.relevant || _minRating != null;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 20, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded, color: AppColors.textPrimary),
                  ),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.only(left: 14, right: 4),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceMuted,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.search_rounded, size: 20, color: AppColors.textFaint),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _controller,
                              autofocus: true,
                              textInputAction: TextInputAction.search,
                              onChanged: _onChanged,
                              onSubmitted: _submit,
                              decoration: const InputDecoration(
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(vertical: 13),
                                border: InputBorder.none,
                                hintText: 'Cari di Petope',
                                hintStyle: TextStyle(fontSize: 14, color: AppColors.textFaint),
                              ),
                            ),
                          ),
                          if (_controller.text.isNotEmpty)
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: () {
                                _controller.clear();
                                _onChanged('');
                              },
                              icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textFaint),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 52,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
                children: [
                  _FilterChip(
                    icon: Icons.swap_vert_rounded,
                    label: _sort.label,
                    active: _sort != _Sort.relevant,
                    onTap: _pickSort,
                  ),
                  const SizedBox(width: 8),
                  _FilterChip(
                    icon: Icons.star_rounded,
                    label: _minRating == null ? 'Rating' : (_minRating == 5 ? '5' : '$_minRating ke atas'),
                    active: _minRating != null,
                    onTap: _pickRating,
                  ),
                  if (filtered) ...[
                    const SizedBox(width: 4),
                    TextButton(
                      onPressed: _resetFilters,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                      child: const Text('Reset'),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(child: _results()),
          ],
        ),
      ),
    );
  }

  Widget _results() {
    if (_loading && _products == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 34, color: AppColors.textFaint),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
              const SizedBox(height: 10),
              OutlinedButton(onPressed: _search, child: const Text('Coba lagi')),
            ],
          ),
        ),
      );
    }
    final products = _products ?? const <Product>[];
    if (products.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.search_off_rounded, size: 40, color: AppColors.textFaint),
              const SizedBox(height: 10),
              Text(
                _controller.text.trim().isEmpty && _minRating == null
                    ? 'Belum ada produk siap beli.'
                    : 'Produk yang kamu cari belum ada.\nCoba kata lain atau ubah filternya.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }
    return Stack(
      children: [
        GridView.builder(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 24),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: products.length + (_loadingMore ? 1 : 0),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: 0.63,
          ),
          itemBuilder: (context, i) {
            if (i >= products.length) return const Center(child: CircularProgressIndicator());
            final product = products[i];
            return MarketProductCard(
              product: product,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => ProductDetailScreen(product: product)),
              ),
            );
          },
        ),
        // A new search keeps the old results visible under a thin progress bar.
        if (_loading) const Positioned(top: 0, left: 0, right: 0, child: LinearProgressIndicator(minHeight: 2)),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _FilterChip({required this.icon, required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.purple : AppColors.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active ? AppColors.purple.withValues(alpha: 0.08) : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? AppColors.purple : AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: icon == Icons.star_rounded && active ? const Color(0xFFFFB400) : color),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: active ? AppColors.purple : AppColors.textPrimary)),
            const SizedBox(width: 2),
            Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: color),
          ],
        ),
      ),
    );
  }
}

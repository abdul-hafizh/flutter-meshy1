import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/nearby_merchant.dart';
import '../providers/active_address_controller.dart';
import '../providers/auth_controller.dart';
import '../services/auth_service.dart' show ApiException;
import '../services/merchant_service.dart';
import '../theme/app_theme.dart';
import 'store_filter.dart';
import 'store_presence.dart';
import 'store_status.dart';

/// Full-screen store chooser (the prompt screen, and "Produk Siap Print" on
/// the home screen) — city, distance, rating and total grams sold per store,
/// like an online marketplace. Pops the chosen [NearbyMerchant].
class StorePickerScreen extends StatefulWidget {
  final String? selectedId;
  final String title;

  /// Shown above the list — what picking a store leads to.
  final String? subtitle;

  /// Only stores serving this kategori produk (MerchantService.scopePrompt / scopePrintFile).
  final String? scope;

  const StorePickerScreen({super.key, this.selectedId, this.title = 'Pilih Toko', this.subtitle, this.scope});

  @override
  State<StorePickerScreen> createState() => _StorePickerScreenState();
}

class _StorePickerScreenState extends State<StorePickerScreen> {
  List<NearbyMerchant> _stores = [];
  bool _loading = true;
  String? _error;
  StoreFilter _filter = const StoreFilter();
  int _visible = kStorePageSize;
  bool _loadingMore = false;
  int _page = 0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final stores = await MerchantService.listNearbyForMe(
        token: token,
        address: context.read<ActiveAddressController>().address,
        scope: widget.scope,
      );
      if (!mounted) return;
      setState(() => _stores = stores);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Gagal memuat daftar toko.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setFilter(StoreFilter filter) {
    setState(() {
      _filter = filter;
      _visible = kStorePageSize;
      _loadingMore = false;
      _page++;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// The spinner below the last store came into view: the next 10 stores after a moment.
  Future<void> _showMore() async {
    if (_loadingMore) return;
    _loadingMore = true;
    final page = _page;
    await Future.delayed(kStorePageDelay);
    if (!mounted || page != _page) return;
    setState(() {
      _visible += kStorePageSize;
      _loadingMore = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final matches = _filter.apply(_stores);
    final stores = matches.take(_visible).toList();
    final hasMore = stores.length < matches.length;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: AppColors.background,
        surfaceTintColor: Colors.transparent,
      ),
      body: Column(
        children: [
          if (widget.subtitle != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(widget.subtitle!, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
            ),
          const SizedBox(height: 4),
          StoreFilterBar(stores: _stores, filter: _filter, onChanged: _setFilter, horizontalPadding: 20),
          const SizedBox(height: 6),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _Message(text: _error!, onRetry: _load)
                    : stores.isEmpty
                        ? _filter.isNarrowing
                            ? SingleChildScrollView(child: NoStoreMatch(onReset: () => _setFilter(const StoreFilter())))
                            : const _Message(text: 'Belum ada toko.')
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.separated(
                              controller: _scroll,
                              // Even a short list can be pulled to refresh.
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                              itemCount: stores.length + (hasMore ? 1 : 0),
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (_, i) {
                                if (i == stores.length) {
                                  _showMore();
                                  return const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 12),
                                    child: Center(child: CircularProgressIndicator()),
                                  );
                                }
                                return StoreSummaryTile(
                                  store: stores[i],
                                  selected: stores[i].id == widget.selectedId,
                                  onTap: () => Navigator.of(context).pop(stores[i]),
                                );
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;

  const _Message({required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary)),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onRetry, child: const Text('Coba lagi')),
            ],
          ],
        ),
      ),
    );
  }
}

/// One store: avatar, name (+ "Tutup"), city, rating, grams sold, distance.
class StoreSummaryTile extends StatelessWidget {
  final NearbyMerchant store;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? trailing;

  /// "Online" / "Terakhir online …" beside the name (the store's own page).
  final bool showPresence;

  const StoreSummaryTile({
    super.key,
    required this.store,
    this.selected = false,
    this.onTap,
    this.trailing,
    this.showPresence = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? AppColors.purple : AppColors.border, width: selected ? 1.6 : 1),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: AppColors.surfaceMuted,
                backgroundImage: store.avatar != null && store.avatar!.isNotEmpty ? NetworkImage(store.avatar!) : null,
                child: store.avatar == null || store.avatar!.isEmpty
                    ? const Icon(Icons.storefront_rounded, size: 20, color: AppColors.purple)
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Wraps: a long name or "Terakhir online …" goes to the next line.
                    Wrap(
                      spacing: 10,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          store.fullName.isNotEmpty ? store.fullName : 'Toko',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                        ),
                        if (showPresence) StorePresenceBadge.of(store, fontSize: 12),
                        if (store.operatingStatus?.isClosed == true) StoreStatusBadge(status: store.operatingStatus),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        const Icon(Icons.place_outlined, size: 13, color: AppColors.textFaint),
                        const SizedBox(width: 3),
                        Flexible(
                          child: Text(
                            store.cityName ?? store.locationLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                        ),
                        if (store.distanceLabel.isNotEmpty)
                          Text(
                            ' · ~${store.distanceLabel}',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.star_rounded, size: 14, color: Color(0xFFF5A623)),
                            const SizedBox(width: 2),
                            Text(
                              store.hasRating ? '${store.rating} (${store.totalReviews})' : 'Belum ada rating',
                              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.scale_outlined, size: 13, color: AppColors.purple),
                            const SizedBox(width: 3),
                            Text(
                              store.soldLabel,
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.purple),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              trailing ??
                  Icon(
                    selected ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
                    color: AppColors.purple,
                    size: selected ? 22 : 24,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

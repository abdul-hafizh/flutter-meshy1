import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/nearby_merchant.dart';
import '../../models/user_address.dart';
import '../../providers/active_address_controller.dart';
import '../../providers/auth_controller.dart';
import '../../screens/store_screen.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/merchant_service.dart';
import '../../theme/app_theme.dart';
import '../store_filter.dart';
import '../store_picker.dart';

/// "Semua Toko" at the bottom of the home screen — every store, whatever its
/// distance, closest to the active delivery address first. The backend sends
/// the whole list at once; [AllStoresSectionState.showMore] reveals it 10 at a
/// time as the page is scrolled, after a short loading spinner.
class AllStoresSection extends StatefulWidget {
  const AllStoresSection({super.key});

  @override
  State<AllStoresSection> createState() => AllStoresSectionState();
}

class AllStoresSectionState extends State<AllStoresSection> {
  String? _loadedFor;

  /// Latest request — an older one finishing late (address changed) is ignored.
  int _request = 0;
  bool _loading = true;
  String? _error;
  List<NearbyMerchant> _stores = const [];
  StoreFilter _filter = const StoreFilter();

  /// [_stores] after [_filter].
  List<NearbyMerchant> _matches = const [];
  int _visible = kStorePageSize;

  /// The spinner is showing before the next page; bumped when the list resets
  /// (filter, address) so a page due from before is dropped.
  bool _loadingMore = false;
  int _page = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final address = context.watch<ActiveAddressController>().address;
    final key = address == null ? 'none' : '${address.id}:${address.latitude}:${address.longitude}';
    if (key == _loadedFor) return;
    _loadedFor = key;
    _resetPages();
    _load(address);
  }

  /// Home tab opened again: refreshes the list, keeping what's already shown.
  Future<void> reload() => _load(context.read<ActiveAddressController>().address);

  /// Called by the home screen when it is scrolled near the bottom.
  /// Shows the loading spinner for a moment, then the next 10 stores. Ignored while a page is on its way.
  Future<void> showMore() async {
    if (_loadingMore || _visible >= _matches.length) return;
    final page = _page;
    setState(() => _loadingMore = true);
    await Future.delayed(kStorePageDelay);
    if (!mounted || page != _page) return;
    setState(() {
      _visible += kStorePageSize;
      _loadingMore = false;
    });
  }

  void _resetPages() {
    _visible = kStorePageSize;
    _loadingMore = false;
    _page++;
  }

  void _setFilter(StoreFilter filter) => setState(() {
        _filter = filter;
        _matches = filter.apply(_stores);
        _resetPages();
      });

  Future<void> _load(UserAddress? address) async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    final request = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    String? error;
    List<NearbyMerchant>? stores;
    try {
      stores = await MerchantService.listNearbyForMe(token: token, address: address);
    } on ApiException catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Gagal memuat daftar toko.';
    }
    if (!mounted || request != _request) return;
    setState(() {
      if (stores != null) {
        _stores = stores;
        _matches = _filter.apply(stores);
      }
      _error = error;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Semua Toko', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
            ),
            if (_stores.isNotEmpty)
              Text('${_matches.length} toko', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ],
        ),
        const SizedBox(height: 12),
        if (_stores.isNotEmpty) ...[
          StoreFilterBar(stores: _stores, filter: _filter, onChanged: _setFilter),
          const SizedBox(height: 12),
          ConstrainedBox(
            // Few matches: keeps the page tall enough that the filter doesn't
            // jump away under the customer's finger.
            constraints: BoxConstraints(minHeight: _filter.isNarrowing ? MediaQuery.sizeOf(context).height * 0.6 : 0),
            child: Column(
              children: [
                if (_matches.isEmpty) NoStoreMatch(onReset: () => _setFilter(const StoreFilter())),
                for (final store in _matches.take(_visible))
                  Padding(
                    key: ValueKey(store.id),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: StoreSummaryTile(
                      store: store,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreScreen(store: store))),
                    ),
                  ),
                if (_visible < _matches.length)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            ),
          ),
        ] else if (_loading)
          const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator()))
        else if (_error != null)
          Row(
            children: [
              Expanded(child: Text(_error!, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary))),
              TextButton(onPressed: reload, child: const Text('Coba lagi')),
            ],
          )
        else
          const Text('Belum ada toko.', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
      ],
    );
  }
}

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
import '../store_picker.dart';

/// "Semua Toko" at the bottom of the home screen — every store, whatever its
/// distance, closest to the active delivery address first. The backend sends
/// the whole list at once; [AllStoresSectionState.showMore] reveals it a page
/// at a time as the page is scrolled (like the Market).
class AllStoresSection extends StatefulWidget {
  const AllStoresSection({super.key});

  @override
  State<AllStoresSection> createState() => AllStoresSectionState();
}

class AllStoresSectionState extends State<AllStoresSection> {
  static const _pageSize = 10;

  String? _loadedFor;

  /// Latest request — an older one finishing late (address changed) is ignored.
  int _request = 0;
  bool _loading = true;
  String? _error;
  List<NearbyMerchant> _stores = const [];
  int _visible = _pageSize;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final address = context.watch<ActiveAddressController>().address;
    final key = address == null ? 'none' : '${address.id}:${address.latitude}:${address.longitude}';
    if (key == _loadedFor) return;
    _loadedFor = key;
    _visible = _pageSize;
    _load(address);
  }

  /// Home tab opened again: refreshes the list, keeping what's already shown.
  Future<void> reload() => _load(context.read<ActiveAddressController>().address);

  /// Called by the home screen when it is scrolled near the bottom.
  void showMore() {
    if (_visible >= _stores.length) return;
    setState(() => _visible += _pageSize);
  }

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
      if (stores != null) _stores = stores;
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
              Text('${_stores.length} toko', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
          ],
        ),
        const SizedBox(height: 12),
        if (_stores.isNotEmpty) ...[
          for (final store in _stores.take(_visible))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: StoreSummaryTile(
                store: store,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoreScreen(store: store))),
              ),
            ),
          if (_visible < _stores.length)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator()),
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

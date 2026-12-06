import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/nearby_merchant.dart';
import '../providers/auth_controller.dart';
import '../screens/store_screen.dart';
import '../services/merchant_service.dart';
import '../theme/app_theme.dart';

/// "Online" or "Terakhir online 5 menit lalu" — the backend counts a store as
/// online when it used the dashboard/app in the last 5 minutes.
String storePresenceLabel(bool isOnline, DateTime? lastSeenAt) {
  if (isOnline) return 'Online';
  if (lastSeenAt == null) return 'Offline';
  final seen = lastSeenAt.toLocal();
  final now = DateTime.now();
  final diff = now.difference(seen);
  String two(int n) => n.toString().padLeft(2, '0');
  if (diff.inMinutes < 1) return 'Terakhir online baru saja';
  if (diff.inMinutes < 60) return 'Terakhir online ${diff.inMinutes} menit lalu';
  if (diff.inHours < 24 && seen.day == now.day) return 'Terakhir online ${diff.inHours} jam lalu';
  final yesterday = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 1));
  if (!seen.isBefore(yesterday)) return 'Terakhir online kemarin ${two(seen.hour)}:${two(seen.minute)}';
  if (diff.inDays < 7) return 'Terakhir online ${diff.inDays} hari lalu';
  return 'Terakhir online ${two(seen.day)}-${two(seen.month)}-${seen.year}';
}

/// Green/grey dot + [storePresenceLabel].
class StorePresenceBadge extends StatelessWidget {
  final bool isOnline;
  final DateTime? lastSeenAt;
  final double fontSize;

  const StorePresenceBadge({super.key, required this.isOnline, required this.lastSeenAt, this.fontSize = 12.5});

  StorePresenceBadge.of(NearbyMerchant store, {Key? key, double fontSize = 12.5})
      : this(key: key, isOnline: store.isOnline, lastSeenAt: store.lastSeenAt, fontSize: fontSize);

  @override
  Widget build(BuildContext context) {
    final color = isOnline ? AppColors.success : AppColors.textFaint;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            storePresenceLabel(isOnline, lastSeenAt),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isOnline ? FontWeight.w700 : FontWeight.w500,
              color: isOnline ? AppColors.success : AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

/// One store's summary (`/merchants/:id/summary`), cached for a minute so a
/// screen showing the same store twice asks once.
class StoreSummaryCache {
  StoreSummaryCache._();

  static final Map<String, ({DateTime at, Future<NearbyMerchant> future})> _cache = {};

  static Future<NearbyMerchant> get(String token, String merchantId, {bool fresh = false}) {
    final key = merchantId.toLowerCase();
    final hit = _cache[key];
    if (!fresh && hit != null && DateTime.now().difference(hit.at) < const Duration(minutes: 1)) return hit.future;
    final future = MerchantService.summary(token: token, merchantId: merchantId);
    _cache[key] = (at: DateTime.now(), future: future);
    future.catchError((_) {
      _cache.remove(key);
      return const NearbyMerchant(id: '', fullName: '');
    });
    return future;
  }
}

/// The store's online status, loaded by id (nothing while loading or when the store can't be found).
class StorePresenceLine extends StatefulWidget {
  final String merchantId;
  final double fontSize;

  const StorePresenceLine({super.key, required this.merchantId, this.fontSize = 12.5});

  @override
  State<StorePresenceLine> createState() => _StorePresenceLineState();
}

class _StorePresenceLineState extends State<StorePresenceLine> {
  Future<NearbyMerchant>? _future;

  @override
  void initState() {
    super.initState();
    final token = context.read<AuthController>().token;
    if (token != null && widget.merchantId.isNotEmpty) _future = StoreSummaryCache.get(token, widget.merchantId);
  }

  @override
  Widget build(BuildContext context) {
    if (_future == null) return const SizedBox.shrink();
    return FutureBuilder<NearbyMerchant>(
      future: _future,
      builder: (context, snap) {
        final s = snap.data;
        if (s == null || s.id.isEmpty) return const SizedBox.shrink();
        return StorePresenceBadge.of(s, fontSize: widget.fontSize);
      },
    );
  }
}

/// Opens the store's page. With [store] it opens straight away; otherwise the
/// store is loaded first.
Future<void> openStoreProfile(BuildContext context, String merchantId, {NearbyMerchant? store}) async {
  if (merchantId.isEmpty) return;
  final navigator = Navigator.of(context);
  if (store != null) {
    await navigator.push(MaterialPageRoute(builder: (_) => StoreScreen(store: store)));
    return;
  }
  final token = context.read<AuthController>().token;
  if (token == null) return;
  final messenger = ScaffoldMessenger.of(context);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: CircularProgressIndicator()),
  );
  NearbyMerchant? loaded;
  try {
    loaded = await StoreSummaryCache.get(token, merchantId, fresh: true);
  } catch (_) {
    loaded = null;
  }
  navigator.pop();
  if (loaded == null || loaded.id.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('Profil toko belum bisa dibuka.')));
    return;
  }
  final s = loaded;
  await navigator.push(MaterialPageRoute(builder: (_) => StoreScreen(store: s)));
}

/// A store's round photo that opens its page when tapped.
class StoreAvatar extends StatelessWidget {
  final String merchantId;
  final String? avatar;
  final double radius;
  final Color backgroundColor;
  final NearbyMerchant? store;

  const StoreAvatar({
    super.key,
    required this.merchantId,
    required this.avatar,
    required this.radius,
    this.backgroundColor = AppColors.surfaceMuted,
    this.store,
  });

  @override
  Widget build(BuildContext context) {
    final hasPhoto = avatar != null && avatar!.isNotEmpty;
    return Semantics(
      button: true,
      label: 'Lihat profil toko',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: merchantId.isEmpty ? null : () => openStoreProfile(context, merchantId, store: store),
        child: CircleAvatar(
          radius: radius,
          backgroundColor: backgroundColor,
          backgroundImage: hasPhoto ? NetworkImage(avatar!) : null,
          child: hasPhoto ? null : Icon(Icons.storefront_rounded, size: radius * 0.9, color: AppColors.purple),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../models/nearby_merchant.dart';
import '../theme/app_theme.dart';

/// Stores shown at first, and added each time the list is scrolled to its end.
const kStorePageSize = 10;

/// How long the loading spinner shows before the next [kStorePageSize] stores
/// appear (the list is already loaded; this keeps "10, loading, 10 more" visible).
const kStorePageDelay = Duration(milliseconds: 700);

enum StoreSort {
  nearest('Terdekat'),
  rating('Rating Tertinggi'),
  sold('Terlaris');

  final String label;
  const StoreSort(this.label);
}

/// What the customer picked in a [StoreFilterBar]. Applied on the device: the
/// backend sends every store at once.
class StoreFilter {
  final String search;
  final StoreSort sort;
  final bool openOnly;
  final bool onlineOnly;
  final bool topRatedOnly;
  final String? city;

  const StoreFilter({
    this.search = '',
    this.sort = StoreSort.nearest,
    this.openOnly = false,
    this.onlineOnly = false,
    this.topRatedOnly = false,
    this.city,
  });

  StoreFilter copyWith({String? search, StoreSort? sort, bool? openOnly, bool? onlineOnly, bool? topRatedOnly}) => StoreFilter(
        search: search ?? this.search,
        sort: sort ?? this.sort,
        openOnly: openOnly ?? this.openOnly,
        onlineOnly: onlineOnly ?? this.onlineOnly,
        topRatedOnly: topRatedOnly ?? this.topRatedOnly,
        city: city,
      );

  /// Separate from [copyWith] because null means "every city".
  StoreFilter withCity(String? city) => StoreFilter(
        search: search,
        sort: sort,
        openOnly: openOnly,
        onlineOnly: onlineOnly,
        topRatedOnly: topRatedOnly,
        city: city,
      );

  /// Some stores may be hidden (sorting alone hides none).
  bool get isNarrowing => search.trim().isNotEmpty || openOnly || onlineOnly || topRatedOnly || city != null;

  List<NearbyMerchant> apply(List<NearbyMerchant> stores) {
    final q = search.trim().toLowerCase();
    final list = [
      for (final s in stores)
        if ((q.isEmpty ||
                s.fullName.toLowerCase().contains(q) ||
                (s.cityName ?? '').toLowerCase().contains(q) ||
                s.locationLine.toLowerCase().contains(q)) &&
            (!openOnly || s.operatingStatus?.isClosed != true) &&
            (!onlineOnly || s.isOnline) &&
            (!topRatedOnly || (s.hasRating && s.rating! >= 4)) &&
            (city == null || s.cityName == city))
          s,
    ];
    // The backend's order is already closest first (then same city); it also
    // decides between stores with an equal rating or weight sold.
    if (sort == StoreSort.nearest) return list;
    final rank = {for (var i = 0; i < list.length; i++) list[i]: i};
    list.sort((a, b) {
      final byChoice = sort == StoreSort.rating
          ? (b.hasRating ? b.rating! : 0.0).compareTo(a.hasRating ? a.rating! : 0.0)
          : b.soldGrams.compareTo(a.soldGrams);
      return byChoice != 0 ? byChoice : rank[a]!.compareTo(rank[b]!);
    });
    return list;
  }
}

/// Search field plus one row of chips: sort order, city, open, online, rating.
class StoreFilterBar extends StatefulWidget {
  /// Every loaded store — the city choices come from these.
  final List<NearbyMerchant> stores;
  final StoreFilter filter;
  final ValueChanged<StoreFilter> onChanged;

  /// Side padding; the chips scroll through it to the screen edge.
  final double horizontalPadding;

  const StoreFilterBar({
    super.key,
    required this.stores,
    required this.filter,
    required this.onChanged,
    this.horizontalPadding = 0,
  });

  @override
  State<StoreFilterBar> createState() => _StoreFilterBarState();
}

class _StoreFilterBarState extends State<StoreFilterBar> {
  late final _search = TextEditingController(text: widget.filter.search);

  @override
  void didUpdateWidget(StoreFilterBar old) {
    super.didUpdateWidget(old);
    // Cleared from outside ("Hapus filter").
    if (widget.filter.search != _search.text) _search.text = widget.filter.search;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _pickCity() async {
    final cities = {
      for (final s in widget.stores)
        if (s.cityName != null && s.cityName!.isNotEmpty) s.cityName!,
    }.toList()
      ..sort();
    // '' = every city; null = closed without choosing.
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text('Pilih Kota', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
            ),
            for (final city in ['', ...cities])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                title: Text(city.isEmpty ? 'Semua kota' : city, style: const TextStyle(fontSize: 14)),
                trailing: city == (widget.filter.city ?? '') ? const Icon(Icons.check_rounded, color: AppColors.purple) : null,
                onTap: () => Navigator.of(context).pop(city),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    widget.onChanged(widget.filter.withCity(picked.isEmpty ? null : picked));
  }

  Widget _chip(String label, bool selected, VoidCallback onTap, {IconData? trailing}) {
    final color = selected ? AppColors.purple : AppColors.textSecondary;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            if (trailing != null) Icon(trailing, size: 16, color: color),
          ],
        ),
        selected: selected,
        showCheckmark: false,
        selectedColor: AppColors.purple.withValues(alpha: 0.12),
        labelStyle: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color),
        side: BorderSide(color: selected ? AppColors.purple : AppColors.border),
        onSelected: (_) => onTap(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.filter;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppColors.border),
    );
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
          child: TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
            onChanged: (text) => widget.onChanged(f.copyWith(search: text)),
            decoration: InputDecoration(
              hintText: 'Cari nama toko atau kota',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: f.search.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Hapus pencarian',
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => widget.onChanged(f.copyWith(search: '')),
                    ),
              filled: true,
              fillColor: AppColors.surface,
              isDense: true,
              border: border,
              enabledBorder: border,
            ),
          ),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: widget.horizontalPadding),
          child: Row(
            children: [
              for (final sort in StoreSort.values)
                _chip(sort.label, f.sort == sort, () => widget.onChanged(f.copyWith(sort: sort))),
              Container(width: 1, height: 22, margin: const EdgeInsets.only(right: 8), color: AppColors.border),
              _chip(f.city ?? 'Kota', f.city != null, _pickCity, trailing: Icons.arrow_drop_down_rounded),
              _chip('Buka sekarang', f.openOnly, () => widget.onChanged(f.copyWith(openOnly: !f.openOnly))),
              _chip('Online', f.onlineOnly, () => widget.onChanged(f.copyWith(onlineOnly: !f.onlineOnly))),
              _chip('Rating 4+', f.topRatedOnly, () => widget.onChanged(f.copyWith(topRatedOnly: !f.topRatedOnly))),
            ],
          ),
        ),
      ],
    );
  }
}

/// Shown when no store matches the filter.
class NoStoreMatch extends StatelessWidget {
  final VoidCallback onReset;

  const NoStoreMatch({super.key, required this.onReset});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Tidak ada toko yang cocok.', style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            const SizedBox(height: 8),
            OutlinedButton(onPressed: onReset, child: const Text('Hapus filter')),
          ],
        ),
      ),
    );
  }
}

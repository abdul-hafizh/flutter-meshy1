import '../utils/sold_format.dart';
import '../services/api_config.dart';
import '../services/tax_config.dart';
import 'operating_status.dart';

int _toInt(dynamic v) => v is int ? v : (v is num ? v.round() : int.tryParse('$v') ?? 0);

/// "Rp 12.345" with PPN included — what the customer sees.
String _ppnRupiah(int price) {
  final s = TaxConfig.withPpn(price).toString();
  final buf = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    final posFromEnd = s.length - i;
    buf.write(s[i]);
    if (posFromEnd > 1 && posFromEnd % 3 == 1) buf.write('.');
  }
  return 'Rp $buf';
}

/// One varian of a [Product] ("Merah", "Biru Besar", …) with its own
/// weight, price, stock and photo (one of the product's photos).
class ProductVariant {
  final String id;
  final String name;
  final int? weight;

  /// Null = no price yet (can't be bought).
  final int? price;
  final int stock;
  final String? imagePath;

  const ProductVariant({required this.id, required this.name, this.weight, this.price, this.stock = 0, this.imagePath});

  factory ProductVariant.fromJson(Map<String, dynamic> json) => ProductVariant(
        id: json['Id']?.toString() ?? '',
        name: json['VariantName']?.toString() ?? '',
        weight: json['Weight'] == null ? null : _toInt(json['Weight']),
        price: json['Price'] == null ? null : _toInt(json['Price']),
        stock: _toInt(json['Stock']),
        imagePath: (json['ImagePath']?.toString().isNotEmpty ?? false) ? json['ImagePath'].toString() : null,
      );

  bool get available => stock > 0 && price != null;

  String get priceLabel => price == null ? 'Harga belum tersedia' : _ppnRupiah(price!);
}

/// A ready-made product a merchant sells directly (already priced, with
/// stock) — distinct from an [AiModel] job, which is a customer's own custom
/// 3D-print request. Backed by the backend's `Products` table.
class Product {
  final String id;
  final String productName;
  final String? description;
  final int price;
  final String? thumbnailPath;

  /// Every photo in order (the first = [thumbnailPath]); older products have just the thumbnail.
  final List<String> images;

  /// The product's optional video (10–20 seconds), for the whole product — not per variant.
  final String? videoPath;
  final int stock;
  final String? categoryName;
  final String? sellerId;
  final String? sellerName;
  final String? sellerAvatar;

  /// The seller's "jam operasional" state (null = unknown/not sent).
  final OperatingStatus? sellerStatus;
  final bool isPublished;

  /// Average of the ratings on orders containing this product (null = none yet).
  final double? avgRating;
  final int ratingCount;

  /// Sold in completed orders: total grams and units.
  final int soldGrams;
  final int soldUnits;

  /// Varian produk. With variants, [price] is the cheapest one ("mulai dari"),
  /// [priceMax] the most expensive and [stock] all of them together. The list
  /// only says [hasVariants]; [variants] comes with the product's own detail.
  final bool hasVariants;
  final int? priceMax;
  final List<ProductVariant> variants;

  const Product({
    required this.id,
    required this.productName,
    this.description,
    required this.price,
    this.thumbnailPath,
    this.images = const [],
    this.videoPath,
    this.stock = 0,
    this.categoryName,
    this.sellerId,
    this.sellerName,
    this.sellerAvatar,
    this.sellerStatus,
    this.isPublished = false,
    this.avgRating,
    this.ratingCount = 0,
    this.soldGrams = 0,
    this.soldUnits = 0,
    this.hasVariants = false,
    this.priceMax,
    this.variants = const [],
  });

  factory Product.fromJson(Map<String, dynamic> json) {
    final category = json['Category'];
    final seller = json['Seller'];
    return Product(
      id: json['Id']?.toString() ?? '',
      productName: json['ProductName']?.toString() ?? '',
      description: json['Description']?.toString(),
      price: json['Price'] is int ? json['Price'] as int : int.tryParse('${json['Price']}') ?? 0,
      thumbnailPath: json['ThumbnailPath']?.toString(),
      images: json['Images'] is List
          ? (json['Images'] as List).map((e) => e?.toString() ?? '').where((e) => e.isNotEmpty).toList()
          : [if ((json['ThumbnailPath']?.toString() ?? '').isNotEmpty) json['ThumbnailPath'].toString()],
      videoPath: (json['VideoPath']?.toString().isNotEmpty ?? false) ? json['VideoPath'].toString() : null,
      stock: json['Stock'] is int ? json['Stock'] as int : int.tryParse('${json['Stock']}') ?? 0,
      categoryName: category is Map<String, dynamic> ? category['Name']?.toString() : null,
      sellerId: seller is Map<String, dynamic> ? seller['Id']?.toString() : json['SellerId']?.toString(),
      sellerName: seller is Map<String, dynamic> ? seller['FullName']?.toString() : null,
      sellerAvatar: seller is Map<String, dynamic> ? ApiConfig.assetUrlOrNull(seller['Avatar']?.toString()) : null,
      sellerStatus: seller is Map<String, dynamic> ? OperatingStatus.tryParse(seller['OperatingStatus']) : null,
      isPublished: json['IsPublished'] == true || json['IsPublished'] == 1,
      avgRating: json['AvgRating'] is num ? (json['AvgRating'] as num).toDouble() : double.tryParse('${json['AvgRating']}'),
      ratingCount: int.tryParse('${json['RatingCount'] ?? 0}') ?? 0,
      soldGrams: (json['SoldGrams'] is num ? (json['SoldGrams'] as num).round() : int.tryParse('${json['SoldGrams']}')) ?? 0,
      soldUnits: (json['SoldUnits'] is num ? (json['SoldUnits'] as num).round() : int.tryParse('${json['SoldUnits']}')) ?? 0,
      hasVariants: json['HasVariants'] == true,
      priceMax: json['PriceMax'] == null ? null : _toInt(json['PriceMax']),
      variants: json['Variants'] is List
          ? (json['Variants'] as List).whereType<Map<String, dynamic>>().map(ProductVariant.fromJson).toList()
          : const [],
    );
  }

  bool get inStock => stock > 0;

  bool get hasRating => avgRating != null && ratingCount > 0;

  String get ratingLabel => hasRating ? '${avgRating!.toStringAsFixed(1).replaceAll('.0', '')} ($ratingCount)' : 'Belum ada rating';

  /// Units sold (the product rating shows quantity, not grams — the store
  /// card shows grams): "12 terjual" / "1.2rb terjual"; null = not sold yet.
  String? get soldLabel => soldUnits > 0 ? '${shortCount(soldUnits)} terjual' : null;

  /// The price with PPN included — what the customer sees. With variants of
  /// different prices: "mulai Rp …" (the cheapest).
  String get priceLabel {
    final label = _ppnRupiah(price);
    return hasVariants && (priceMax ?? price) > price ? 'mulai $label' : label;
  }
}

/// A product category option, as returned by `GET /product-categories`.
class ProductCategoryOption {
  final int id;
  final String name;

  const ProductCategoryOption({required this.id, required this.name});

  factory ProductCategoryOption.fromJson(Map<String, dynamic> json) {
    return ProductCategoryOption(
      id: json['Id'] is int ? json['Id'] as int : int.tryParse('${json['Id']}') ?? 0,
      name: json['Name']?.toString() ?? '',
    );
  }
}

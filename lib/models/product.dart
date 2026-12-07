import '../utils/sold_format.dart';
import '../services/api_config.dart';
import '../services/tax_config.dart';
import 'operating_status.dart';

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

  const Product({
    required this.id,
    required this.productName,
    this.description,
    required this.price,
    this.thumbnailPath,
    this.images = const [],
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
    );
  }

  bool get inStock => stock > 0;

  bool get hasRating => avgRating != null && ratingCount > 0;

  String get ratingLabel => hasRating ? '${avgRating!.toStringAsFixed(1).replaceAll('.0', '')} ($ratingCount)' : 'Belum ada rating';

  /// Units sold (the product rating shows quantity, not grams — the store
  /// card shows grams): "12 terjual" / "1.2rb terjual"; null = not sold yet.
  String? get soldLabel => soldUnits > 0 ? '${shortCount(soldUnits)} terjual' : null;

  /// The price with PPN included — what the customer sees.
  String get priceLabel {
    final s = TaxConfig.withPpn(price).toString();
    final buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final posFromEnd = s.length - i;
      buf.write(s[i]);
      if (posFromEnd > 1 && posFromEnd % 3 == 1) buf.write('.');
    }
    return 'Rp $buf';
  }
}

/// A product category option, as returned by `GET /product-categories`.
class ProductCategoryOption {
  final int id;
  final String name;

  /// The kategori's home card action ('MARKET' | 'PROMPT' | 'PRINT_FILE'), if any.
  final String? homeAction;

  const ProductCategoryOption({required this.id, required this.name, this.homeAction});

  /// "File Via Prompt" / "File Siap Print": a customer's own file, not sold in the market.
  bool get isCustomerFile => const {'PROMPT', 'PRINT_FILE'}.contains(homeAction?.toUpperCase());

  factory ProductCategoryOption.fromJson(Map<String, dynamic> json) {
    return ProductCategoryOption(
      id: json['Id'] is int ? json['Id'] as int : int.tryParse('${json['Id']}') ?? 0,
      name: json['Name']?.toString() ?? '',
      homeAction: json['HomeAction']?.toString(),
    );
  }
}

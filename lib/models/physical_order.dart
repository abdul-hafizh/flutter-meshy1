import 'ai_job.dart';
import '../services/api_config.dart';
import '../services/tax_config.dart';
import 'operating_status.dart';

/// Item categories (same as the backend's utils/itemCategory.js): a ready-made
/// product ("Barang Jadi") keeps its own name; the others are named after these.
const kItemCategoryPrompt = 'File Via Prompt';
const kItemCategoryPrintFile = 'File Siap Print';

class OrderStatusInfo {
  final int id;
  final String name;
  final String? colorCode;
  final bool isCompleted;

  const OrderStatusInfo({required this.id, required this.name, this.colorCode, this.isCompleted = false});

  factory OrderStatusInfo.fromJson(Map<String, dynamic> json) {
    return OrderStatusInfo(
      id: json['Id'] is int ? json['Id'] as int : int.tryParse('${json['Id']}') ?? 0,
      name: json['Name']?.toString() ?? '',
      colorCode: json['ColorCode']?.toString(),
      isCompleted: json['IsCompleted'] == true,
    );
  }
}

class OrderStatusHistoryEntry {
  final int? statusId;
  final String? remarks;
  final DateTime? createdAt;

  const OrderStatusHistoryEntry({this.statusId, this.remarks, this.createdAt});

  factory OrderStatusHistoryEntry.fromJson(Map<String, dynamic> json) {
    return OrderStatusHistoryEntry(
      statusId: json['StatusId'] is int ? json['StatusId'] as int : int.tryParse('${json['StatusId']}'),
      remarks: json['Remarks']?.toString(),
      createdAt: DateTime.tryParse(json['CreatedAt']?.toString() ?? ''),
    );
  }
}

class OrderMerchantInfo {
  final String id;
  final String fullName;
  final String? avatar;
  final OperatingStatus? operatingStatus;

  const OrderMerchantInfo({required this.id, required this.fullName, this.avatar, this.operatingStatus});

  factory OrderMerchantInfo.fromJson(Map<String, dynamic> json) {
    return OrderMerchantInfo(
      id: json['Id']?.toString() ?? '',
      fullName: json['FullName']?.toString() ?? 'Penjual',
      avatar: ApiConfig.assetUrlOrNull(json['Avatar']?.toString()),
      operatingStatus: OperatingStatus.tryParse(json['OperatingStatus']),
    );
  }
}

class OrderProductInfo {
  final String id;
  final String name;
  final String? thumbnailUrl;
  final int? price;

  const OrderProductInfo({required this.id, required this.name, this.thumbnailUrl, this.price});

  /// [variantName]: the order line's varian (snapshot) — shown as "Nama Produk (Varian)".
  factory OrderProductInfo.fromJson(Map<String, dynamic> json, {String? variantName}) {
    final name = json['ProductName']?.toString() ?? 'Produk';
    return OrderProductInfo(
      id: json['Id']?.toString() ?? '',
      name: variantName != null && variantName.isNotEmpty ? '$name ($variantName)' : name,
      thumbnailUrl: json['ThumbnailPath']?.toString(),
      price: json['Price'] is int ? json['Price'] as int : int.tryParse('${json['Price']}'),
    );
  }
}

class PhysicalOrderItem {
  final String id;
  final int? quantity;
  final int? unitPrice;
  final AiModel? aiModel;
  final OrderProductInfo? product;

  /// The product's variant that was bought (null = none).
  final String? variantId;

  /// User.Id of whoever generated [aiModel] (its AI job) — used to tell a
  /// customer's own design apart from the placeholder model older custom
  /// orders were saved with. Null when the backend didn't include the job.
  final String? aiOwnerUserId;

  /// The text prompt behind [aiModel], if it was a text-to-3D job.
  final String? aiPrompt;

  /// The AI job behind [aiModel] and the photos the customer prompted it
  /// with (image-to-3D) — served by GET /ai/jobs/:aiJobId/images/:id.
  final String? aiJobId;
  final List<String> aiPromptImageIds;

  /// SINGLE (satu warna) or MULTI (multicolor), set by the store on a custom order.
  final String? colorType;

  String? get colorTypeLabel => switch (colorType?.toUpperCase()) {
        'MULTI' => 'Multicolor',
        'SINGLE' => 'Satu warna',
        _ => null,
      };

  /// "Gunakan jasa edit" was ticked — on the prompt screen, or when sending a
  /// ready-to-print file (that order is made with the store's price already in).
  final bool editServiceRequested;

  /// The store's price for that edit (once per design), null until set.
  final int? editServiceFee;

  const PhysicalOrderItem({
    required this.id,
    this.quantity,
    this.unitPrice,
    this.aiModel,
    this.product,
    this.variantId,
    this.aiOwnerUserId,
    this.aiPrompt,
    this.aiJobId,
    this.aiPromptImageIds = const [],
    this.colorType,
    this.editServiceRequested = false,
    this.editServiceFee,
  });

  factory PhysicalOrderItem.fromJson(Map<String, dynamic> json) {
    final aiJson = json['AIModel'] is Map<String, dynamic> ? json['AIModel'] as Map<String, dynamic> : null;
    final jobJson = aiJson?['Job'] is Map<String, dynamic> ? aiJson!['Job'] as Map<String, dynamic> : null;
    // DECIMAL column — the API sends it as a string.
    final editFee = double.tryParse('${json['EditServiceFee'] ?? ''}')?.round();
    return PhysicalOrderItem(
      id: json['Id']?.toString() ?? '',
      quantity: json['Quantity'] is int ? json['Quantity'] as int : int.tryParse('${json['Quantity']}'),
      unitPrice: json['UnitPrice'] is int ? json['UnitPrice'] as int : int.tryParse('${json['UnitPrice']}'),
      aiModel: aiJson != null ? AiModel.fromJson(aiJson) : null,
      product: json['Product'] is Map<String, dynamic>
          ? OrderProductInfo.fromJson(json['Product'] as Map<String, dynamic>, variantName: json['VariantName']?.toString())
          : null,
      variantId: json['VariantId']?.toString(),
      aiOwnerUserId: jobJson?['UserId']?.toString(),
      aiPrompt: jobJson?['Prompt']?.toString(),
      aiJobId: jobJson?['Id']?.toString(),
      aiPromptImageIds: (jobJson?['Images'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map((e) => e['Id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(),
      colorType: json['ColorType']?.toString(),
      editServiceRequested: jobJson?['EditServiceRequested'] == true || (editFee ?? 0) > 0,
      editServiceFee: editFee,
    );
  }
}

enum OrderKind { product, aiDesign, custom }

/// What a list row shows for an order: a title, an optional picture, and
/// which kind of order it is.
class OrderDisplay {
  final OrderKind kind;
  final String title;
  final String? imageUrl;

  const OrderDisplay({required this.kind, required this.title, this.imageUrl});
}

class OrderShippingAddress {
  final String? recipientName;
  final String? phone;
  final String? address;
  final String? postalCode;
  final String? cityName;
  final String? provinceName;

  const OrderShippingAddress({this.recipientName, this.phone, this.address, this.postalCode, this.cityName, this.provinceName});

  factory OrderShippingAddress.fromJson(Map<String, dynamic> json) {
    final city = json['City'];
    final province = json['Province'];
    return OrderShippingAddress(
      recipientName: json['RecipientName']?.toString(),
      phone: json['Phone']?.toString(),
      address: json['Address']?.toString(),
      postalCode: json['PostalCode']?.toString(),
      cityName: city is Map<String, dynamic> ? city['Name']?.toString() : null,
      provinceName: province is Map<String, dynamic> ? province['Name']?.toString() : null,
    );
  }

  String get summaryLine {
    final parts = [
      if (address != null && address!.isNotEmpty) address,
      if (cityName != null) cityName,
      if (provinceName != null) provinceName,
      if (postalCode != null && postalCode!.isNotEmpty) postalCode,
    ];
    return parts.join(', ');
  }
}

class ShipmentInfo {
  final String id;
  final String shipmentType;
  final String? courierCompany;
  final String? courierServiceName;
  final int? packageWeight;
  final int? shippingCost;
  final String? trackingNumber;
  final String status;
  final DateTime? shippedAt;
  final DateTime? deliveredAt;

  const ShipmentInfo({
    required this.id,
    this.shipmentType = 'COURIER',
    this.courierCompany,
    this.courierServiceName,
    this.packageWeight,
    this.shippingCost,
    this.trackingNumber,
    this.status = 'PENDING',
    this.shippedAt,
    this.deliveredAt,
  });

  factory ShipmentInfo.fromJson(Map<String, dynamic> json) {
    return ShipmentInfo(
      id: json['Id']?.toString() ?? '',
      shipmentType: json['ShipmentType']?.toString() ?? 'COURIER',
      courierCompany: json['CourierCompany']?.toString(),
      courierServiceName: json['CourierServiceName']?.toString(),
      packageWeight: json['PackageWeight'] is int ? json['PackageWeight'] as int : int.tryParse('${json['PackageWeight']}'),
      shippingCost: json['ShippingCost'] is int ? json['ShippingCost'] as int : int.tryParse('${json['ShippingCost']}'),
      trackingNumber: json['TrackingNumber']?.toString(),
      status: json['Status']?.toString() ?? 'PENDING',
      shippedAt: DateTime.tryParse(json['ShippedAt']?.toString() ?? ''),
      deliveredAt: DateTime.tryParse(json['DeliveredAt']?.toString() ?? ''),
    );
  }

  bool get isPickup => shipmentType == 'PICKUP';

  /// Status in words; "Ambil di Toko" has no parcel, so no "SHIPPED".
  String get statusLabel {
    final s = status.toUpperCase();
    if (isPickup) {
      return switch (s) {
        'SHIPPED' || 'IN_TRANSIT' => 'Siap diambil di toko',
        'DELIVERED' => 'Sudah diambil',
        'CANCELLED' => 'Dibatalkan',
        _ => 'Sedang disiapkan toko',
      };
    }
    return shipmentStatusLabelFor(status);
  }
}

class PaymentInfo {
  final String id;
  final String? paymentNumber;
  final int? amount;
  final String status;
  final String? methodName;

  const PaymentInfo({required this.id, this.paymentNumber, this.amount, this.status = 'PENDING', this.methodName});

  factory PaymentInfo.fromJson(Map<String, dynamic> json) {
    final method = json['PaymentMethod'];
    return PaymentInfo(
      id: json['Id']?.toString() ?? '',
      paymentNumber: json['PaymentNumber']?.toString(),
      amount: json['Amount'] is int ? json['Amount'] as int : int.tryParse('${json['Amount']}'),
      status: json['Status']?.toString() ?? 'PENDING',
      methodName: method is Map<String, dynamic> ? method['Name']?.toString() : null,
    );
  }

  bool get isPaid => status == 'PAID';
}

/// The "Riwayat Pesanan" tabs, Shopee-style (null = Semua). Names are the
/// backend's ?tab= values (GET /orders, /orders/counts).
enum OrderTab { unpaid, packing, shipped, completed, returns, cancelled, review }

extension OrderTabLabel on OrderTab {
  String get label => switch (this) {
        OrderTab.unpaid => 'Belum Bayar',
        OrderTab.packing => 'Dikemas',
        OrderTab.shipped => 'Dikirim',
        OrderTab.completed => 'Selesai',
        OrderTab.returns => 'Pengembalian',
        OrderTab.cancelled => 'Dibatalkan',
        OrderTab.review => 'Beri Penilaian',
      };
}

/// One cut from the refund (biaya layanan, pajak, biaya penanganan retur…).
class ReturnDeduction {
  /// "RETURN_SHIPPING" for the resi retur's cost; older returns' admin cuts have none.
  final String? key;
  final String label;
  final int amount;

  const ReturnDeduction({this.key, required this.label, required this.amount});

  bool get isReturnShipping => key == 'RETURN_SHIPPING';

  static List<ReturnDeduction> listFrom(dynamic raw) => (raw as List<dynamic>? ?? [])
      .whereType<Map<String, dynamic>>()
      .map((e) => ReturnDeduction(key: e['Key']?.toString(), label: e['Label']?.toString() ?? '-', amount: _money(e['Amount'])))
      .toList();
}

/// The store's banding (appeal) of a return, decided by Petope's admin:
/// PENDING, UPHELD (the return stands) or DENIED (the return is refused).
class ReturnAppealInfo {
  final String status;
  final String statusLabel;
  final String reason;
  final String? decisionNote;

  const ReturnAppealInfo({required this.status, required this.statusLabel, required this.reason, this.decisionNote});

  bool get pending => status == 'PENDING';

  static ReturnAppealInfo? fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    return ReturnAppealInfo(
      status: json['Status']?.toString().toUpperCase() ?? 'PENDING',
      statusLabel: json['StatusLabel']?.toString() ?? '',
      reason: json['Reason']?.toString() ?? '',
      decisionNote: json['DecisionNote']?.toString(),
    );
  }
}

/// Resi retur issued through Petope (Biteship): the parcel goes to a courier
/// agent (drop off) and on to the store; its cost is deducted from the refund.
class ReturnShipmentInfo {
  final String courierName;
  final String? courierServiceName;
  final String? waybillId;
  final int shippingCost;

  /// PENDING, SHIPPED, IN_TRANSIT, DELIVERED, CANCELLED, RETURNED.
  final String status;
  final String statusLabel;
  final bool labelAvailable;
  final DateTime? deliveredAt;

  const ReturnShipmentInfo({
    required this.courierName,
    this.courierServiceName,
    this.waybillId,
    this.shippingCost = 0,
    this.status = 'PENDING',
    this.statusLabel = '',
    this.labelAvailable = false,
    this.deliveredAt,
  });

  String get courierLabel => [courierName, if (courierServiceName != null && courierServiceName!.isNotEmpty) courierServiceName!].join(' ');

  static ReturnShipmentInfo? fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    return ReturnShipmentInfo(
      courierName: json['CourierName']?.toString() ?? '-',
      courierServiceName: json['CourierServiceName']?.toString(),
      waybillId: json['WaybillId']?.toString(),
      shippingCost: _money(json['ShippingCost']),
      status: json['Status']?.toString().toUpperCase() ?? 'PENDING',
      statusLabel: json['StatusLabel']?.toString() ?? '',
      labelAvailable: json['LabelAvailable'] == true,
      deliveredAt: DateTime.tryParse(json['DeliveredAt']?.toString() ?? '')?.toLocal(),
    );
  }
}

int _money(dynamic v) => double.tryParse('${v ?? ''}')?.round() ?? 0;

/// Where the customer sends a returned item (the store's address).
class ReturnAddress {
  final String name;
  final String? phone;
  final String address;

  const ReturnAddress({required this.name, this.phone, required this.address});

  static ReturnAddress? fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    final address = json['Address']?.toString() ?? '';
    if (address.isEmpty) return null;
    return ReturnAddress(name: json['Name']?.toString() ?? 'Toko', phone: json['Phone']?.toString(), address: address);
  }
}

/// Pengembalian the customer asked for on an order (one per order).
/// [status]: REQUESTED → APPROVED → ITEM_SHIPPED → ITEM_RECEIVED → REFUNDED
/// (or REJECTED). Without a parcel back: REQUESTED → APPROVED → REFUNDED.
class OrderReturnInfo {
  final String id;
  final String status;
  final String? statusLabel;
  final String reason;
  final String description;
  final String? merchantNote;
  final String? adminNote;
  final int refundAmount;
  final List<String> imageIds;
  final DateTime? createdAt;
  final DateTime? refundedAt;

  /// Paid for the order without shipping, before the cuts.
  final int paidAmount;
  final List<ReturnDeduction> deductions;

  /// The customer sends the item back (own courier, own cost).
  final bool shippingRequired;
  final String? returnCourier;
  final String? returnTrackingNumber;
  final DateTime? returnShippedAt;
  final DateTime? itemReceivedAt;

  /// Last day to send the item back once approved.
  final DateTime? shipBackDeadline;
  final ReturnAddress? returnAddress;

  /// The resi retur issued through Petope, if any.
  final ReturnShipmentInfo? returnShipment;

  /// "Terbitkan Resi Retur" is offered (approved, nothing sent yet).
  final bool canBookReturnShipping;

  /// The store's appeal to Petope's admin, if any.
  final ReturnAppealInfo? appeal;

  const OrderReturnInfo({
    required this.id,
    required this.status,
    this.statusLabel,
    required this.reason,
    required this.description,
    this.merchantNote,
    this.adminNote,
    this.refundAmount = 0,
    this.imageIds = const [],
    this.createdAt,
    this.refundedAt,
    this.paidAmount = 0,
    this.deductions = const [],
    this.shippingRequired = false,
    this.returnCourier,
    this.returnTrackingNumber,
    this.returnShippedAt,
    this.itemReceivedAt,
    this.shipBackDeadline,
    this.returnAddress,
    this.returnShipment,
    this.canBookReturnShipping = false,
    this.appeal,
  });

  /// Approved and waiting for the customer's resi.
  bool get awaitingShipBack => status == 'APPROVED' && shippingRequired;

  factory OrderReturnInfo.fromJson(Map<String, dynamic> json) => OrderReturnInfo(
        id: json['Id']?.toString() ?? '',
        status: json['Status']?.toString().toUpperCase() ?? 'REQUESTED',
        statusLabel: json['StatusLabel']?.toString(),
        reason: json['Reason']?.toString() ?? '',
        description: json['Description']?.toString() ?? '',
        merchantNote: json['MerchantNote']?.toString(),
        adminNote: json['AdminNote']?.toString(),
        // DECIMAL column — the API sends it as a string.
        refundAmount: double.tryParse('${json['RefundAmount'] ?? ''}')?.round() ?? 0,
        imageIds: (json['Images'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map((e) => e['Id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toList(),
        createdAt: DateTime.tryParse(json['CreatedAt']?.toString() ?? '')?.toLocal(),
        refundedAt: DateTime.tryParse(json['RefundedAt']?.toString() ?? '')?.toLocal(),
        paidAmount: _money(json['ItemAmount'] ?? (json['RefundBreakdown'] is Map ? json['RefundBreakdown']['PaidAmount'] : null)),
        deductions: json['RefundBreakdown'] is Map ? ReturnDeduction.listFrom(json['RefundBreakdown']['Deductions']) : const [],
        shippingRequired: json['ReturnShippingRequired'] == true,
        returnCourier: json['ReturnCourier']?.toString(),
        returnTrackingNumber: json['ReturnTrackingNumber']?.toString(),
        returnShippedAt: DateTime.tryParse(json['ReturnShippedAt']?.toString() ?? '')?.toLocal(),
        itemReceivedAt: DateTime.tryParse(json['ItemReceivedAt']?.toString() ?? '')?.toLocal(),
        shipBackDeadline: DateTime.tryParse(json['ShipBackDeadline']?.toString() ?? '')?.toLocal(),
        returnAddress: ReturnAddress.fromJson(json['ReturnAddress']),
        returnShipment: ReturnShipmentInfo.fromJson(json['ReturnShipment']),
        canBookReturnShipping: json['CanBookReturnShipping'] == true,
        appeal: ReturnAppealInfo.fromJson(json['Appeal']),
      );

  String get label =>
      statusLabel ??
      switch (status) {
        'APPROVED' => shippingRequired ? 'Disetujui — Menunggu Barang Dikirim Balik' : 'Disetujui — Menunggu Pengembalian Dana',
        'ITEM_SHIPPED' => 'Barang Dikirim Balik — Menunggu Diterima Toko',
        'ITEM_RECEIVED' => 'Barang Diterima Toko — Menunggu Pengembalian Dana',
        'REJECTED' => 'Ditolak',
        'REFUNDED' => 'Dana Dikembalikan',
        _ => 'Menunggu Persetujuan Toko',
      };
}

/// A physical 3D-print order (`Orders` on the backend, excluding
/// AI-credit purchases). Distinct from an [AiJobSummary] — an order only
/// exists once the customer has picked a merchant for a finished job.
class OrderPrintFile {
  final String id;
  final String fileName;
  final int fileSize;
  final String? materialName;
  final int quantity;

  /// Gambar referensi sent with the file (GET /print-files/:id/images/:imageId).
  final List<String> imageIds;

  const OrderPrintFile({
    required this.id,
    required this.fileName,
    required this.fileSize,
    this.materialName,
    this.quantity = 1,
    this.imageIds = const [],
  });

  factory OrderPrintFile.fromJson(Map<String, dynamic> json) {
    int toInt(dynamic v, int fallback) => v is int ? v : int.tryParse('$v') ?? fallback;
    return OrderPrintFile(
      id: json['Id']?.toString() ?? '',
      fileName: json['FileName']?.toString() ?? 'File cetak',
      fileSize: toInt(json['FileSize'], 0),
      materialName: json['MaterialName']?.toString(),
      quantity: toInt(json['Quantity'], 1),
      imageIds: (json['Images'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map((e) => e['Id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(),
    );
  }

  String get sizeLabel {
    if (fileSize >= 1024 * 1024) return '${(fileSize / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (fileSize >= 1024) return '${(fileSize / 1024).round()} KB';
    return '$fileSize B';
  }
}

/// Batal otomatis: the store has to arrange shipping (cetak resi) before
/// [deadlineAt], or the order is cancelled and the money comes back 100%.
class OrderAutoCancelInfo {
  final DateTime deadlineAt;
  final String ruleLabel;
  final bool overdue;

  const OrderAutoCancelInfo({required this.deadlineAt, required this.ruleLabel, this.overdue = false});

  static OrderAutoCancelInfo? fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    final at = DateTime.tryParse(json['DeadlineAt']?.toString() ?? '')?.toLocal();
    if (at == null) return null;
    return OrderAutoCancelInfo(deadlineAt: at, ruleLabel: json['RuleLabel']?.toString() ?? '', overdue: json['Overdue'] == true);
  }
}

/// A paid order that was cancelled (batal otomatis, by the store or an admin):
/// the 100% refund owed to the customer — waiting for DOKU payout for now.
class OrderRefundInfo {
  final int amount;
  final String source;
  final String sourceLabel;
  final String? reason;
  final String status;
  final String statusLabel;
  final DateTime? createdAt;
  final DateTime? refundedAt;

  const OrderRefundInfo({
    required this.amount,
    required this.source,
    required this.sourceLabel,
    this.reason,
    required this.status,
    required this.statusLabel,
    this.createdAt,
    this.refundedAt,
  });

  bool get isRefunded => status == 'REFUNDED';

  static OrderRefundInfo? fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    final amount = json['Amount'];
    return OrderRefundInfo(
      amount: amount is num ? amount.round() : int.tryParse('$amount') ?? 0,
      source: json['Source']?.toString() ?? '',
      sourceLabel: json['SourceLabel']?.toString() ?? 'Dibatalkan',
      reason: (json['Reason']?.toString() ?? '').isEmpty ? null : json['Reason'].toString(),
      status: json['Status']?.toString() ?? '',
      statusLabel: json['StatusLabel']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['CreatedAt']?.toString() ?? '')?.toLocal(),
      refundedAt: DateTime.tryParse(json['RefundedAt']?.toString() ?? '')?.toLocal(),
    );
  }
}

class PhysicalOrder {
  final String id;
  final String? orderNumber;
  final OrderStatusInfo? status;
  final int? totalAmount;
  final int? subtotalAmount;
  final int? discountAmount;
  final int? taxAmount;
  final int? appFeeAmount;
  final String? notes;

  /// The packing picked at checkout (Master Biaya Packing) — charged on top of
  /// [totalAmount] like shipping; the fee goes to the store. null = none.
  final String? packingName;
  final int packingFeeAmount;

  /// Service charge the customer pays the seller (% of the price after discount),
  /// its PPN included — already part of [totalAmount]. 0 = none.
  final int serviceChargeAmount;
  final double serviceChargePercent;

  /// "Service Charge (5%)" — the row label.
  String get serviceChargeLabel => serviceChargeLabelFor(serviceChargePercent);

  /// AI-design order waiting for the store to confirm the print weight
  /// (and so the price) — it can't be paid yet.
  final bool awaitingMerchantConfirmation;
  final int? rating;
  final String? ratingNotes;

  /// [rating] was given by the system (Rating Otomatis), not the customer.
  final bool autoRated;

  /// When the system rates this order if the customer hasn't (admin's Rating Otomatis); null when it won't.
  final DateTime? autoRatingAt;
  final DateTime? createdAt;
  final OrderMerchantInfo? merchant;
  final List<PhysicalOrderItem> items;
  final OrderShippingAddress? shippingAddress;
  final List<ShipmentInfo> shipments;
  final List<PaymentInfo> payments;
  final List<OrderStatusHistoryEntry> statusHistories;

  /// Ready-to-print files a store's Pesanan Custom was made from (the ones
  /// the customer sent over chat).
  final List<OrderPrintFile> printFiles;

  /// When the system completes this shipped order if the customer doesn't
  /// confirm receipt (admin's Selesai Otomatis); null when it won't.
  final DateTime? autoCompleteAt;

  /// Pengembalian on this order (null = none asked).
  final OrderReturnInfo? returnInfo;

  /// Batal otomatis deadline while the store hasn't arranged shipping (null = none).
  final OrderAutoCancelInfo? autoCancel;

  /// Refund of a paid order that was cancelled (null = none).
  final OrderRefundInfo? refund;

  /// The order detail says "Ajukan Pengembalian" is allowed now (paid, the
  /// parcel has arrived, within the window after completion, not asked before).
  final bool canRequestReturn;

  /// The rating form is allowed now: the parcel has arrived (Biteship DELIVERED,
  /// or a store pickup collected) and the order isn't rated yet.
  final bool canRate;

  /// "Pesanan Diterima" can be pressed: the parcel arrived (Biteship DELIVERED)
  /// or, for a store pickup, the store marked it ready to collect.
  final bool canConfirmReceipt;

  /// Last moment to ask for a return on a completed order (null = no deadline shown).
  final DateTime? returnDeadline;

  /// Discount from a Petope promo (paid by Petope): the one taken once paid,
  /// or — before paying — what the order would get now. 0 = none.
  final int promoDiscountAmount;

  /// "Diskon Membership Gold (10%)" from the backend, null without a discount.
  final String? discountLabel;

  /// Part of this order is left out of the membership discount (a ready-made
  /// product or jasa edit next to a 3D product).
  final bool discountIsPartial;
  final String? promoTitle;

  /// Biaya jasa aplikasi: the one on the order, or — not paid yet and none set
  /// so far — what paying it will add (the backend sets it on the payment).
  int get appFeeDue => (appFeeAmount ?? 0) > 0 || isPaid || isCompleted ? (appFeeAmount ?? 0) : TaxConfig.appFee;

  /// The items (incl. PPN and the service charge) without the app fee, before the promo discount.
  int get itemsAmount => (totalAmount ?? 0) - (appFeeAmount ?? 0);

  /// What the customer pays for the order without shipping: items + app fee + packing − promo discount.
  int get payableItemAmount => itemsAmount + appFeeDue + packingFeeAmount - promoDiscountAmount;

  /// Subtotal and discount with the order's PPN included (PPN isn't shown on its own).
  PpnInclusive get ppn => PpnInclusive.of(subtotal: subtotalAmount ?? 0, discount: discountAmount ?? 0, tax: taxAmount ?? 0);

  const PhysicalOrder({
    required this.id,
    this.orderNumber,
    this.status,
    this.totalAmount,
    this.subtotalAmount,
    this.discountAmount,
    this.taxAmount,
    this.appFeeAmount,
    this.notes,
    this.packingName,
    this.packingFeeAmount = 0,
    this.serviceChargeAmount = 0,
    this.serviceChargePercent = 0,
    this.awaitingMerchantConfirmation = false,
    this.rating,
    this.ratingNotes,
    this.autoRated = false,
    this.autoRatingAt,
    this.createdAt,
    this.merchant,
    this.items = const [],
    this.shippingAddress,
    this.shipments = const [],
    this.payments = const [],
    this.statusHistories = const [],
    this.printFiles = const [],
    this.autoCompleteAt,
    this.returnInfo,
    this.autoCancel,
    this.refund,
    this.canRequestReturn = false,
    this.canRate = false,
    this.canConfirmReceipt = false,
    this.returnDeadline,
    this.promoDiscountAmount = 0,
    this.discountLabel,
    this.discountIsPartial = false,
    this.promoTitle,
  });

  factory PhysicalOrder.fromJson(Map<String, dynamic> json) {
    final promo = json['PromoDiscount'] is Map<String, dynamic> ? json['PromoDiscount'] as Map<String, dynamic> : null;
    int? asInt(dynamic v) => v is int ? v : (v is num ? v.round() : int.tryParse('$v'));
    return PhysicalOrder(
      discountLabel: json['DiscountLabel']?.toString(),
      discountIsPartial: json['DiscountPartial'] == true,
      promoDiscountAmount: asInt(promo?['Amount']) ?? asInt(json['PlatformDiscountAmount']) ?? 0,
      promoTitle: promo?['Title']?.toString(),
      id: json['Id']?.toString() ?? '',
      orderNumber: json['OrderNumber']?.toString(),
      status: json['Status'] is Map<String, dynamic> ? OrderStatusInfo.fromJson(json['Status'] as Map<String, dynamic>) : null,
      totalAmount: json['TotalAmount'] is int ? json['TotalAmount'] as int : int.tryParse('${json['TotalAmount']}'),
      subtotalAmount: json['SubtotalAmount'] is int ? json['SubtotalAmount'] as int : int.tryParse('${json['SubtotalAmount']}'),
      discountAmount: json['DiscountAmount'] is int ? json['DiscountAmount'] as int : int.tryParse('${json['DiscountAmount']}'),
      taxAmount: json['TaxAmount'] is int ? json['TaxAmount'] as int : int.tryParse('${json['TaxAmount']}'),
      appFeeAmount: json['AppFeeAmount'] is int ? json['AppFeeAmount'] as int : int.tryParse('${json['AppFeeAmount']}'),
      notes: json['Notes']?.toString(),
      packingName: (json['PackingName']?.toString() ?? '').isEmpty ? null : json['PackingName'].toString(),
      packingFeeAmount: asInt(json['PackingFeeAmount']) ?? 0,
      serviceChargeAmount: (asInt(json['ServiceChargeAmount']) ?? 0) + (asInt(json['ServiceChargeTaxAmount']) ?? 0),
      serviceChargePercent: double.tryParse('${json['ServiceChargePercent'] ?? ''}') ?? 0,
      awaitingMerchantConfirmation: json['AwaitingMerchantConfirmation'] == true || json['AwaitingMerchantConfirmation'] == 1,
      rating: json['Rating'] is int ? json['Rating'] as int : int.tryParse('${json['Rating']}'),
      ratingNotes: json['RatingNotes']?.toString(),
      autoRated: json['AutoRated'] == true || json['AutoRated'] == 1,
      autoRatingAt: DateTime.tryParse(json['AutoRatingAt']?.toString() ?? '')?.toLocal(),
      createdAt: DateTime.tryParse(json['CreatedAt']?.toString() ?? ''),
      autoCompleteAt: DateTime.tryParse(json['AutoCompleteAt']?.toString() ?? '')?.toLocal(),
      returnInfo: json['Return'] is Map<String, dynamic> ? OrderReturnInfo.fromJson(json['Return'] as Map<String, dynamic>) : null,
      autoCancel: OrderAutoCancelInfo.fromJson(json['AutoCancel']),
      refund: OrderRefundInfo.fromJson(json['Refund']),
      canRequestReturn: json['CanRequestReturn'] == true,
      canRate: json['CanRate'] == true,
      canConfirmReceipt: json['CanConfirmReceipt'] == true,
      returnDeadline: DateTime.tryParse(json['ReturnDeadline']?.toString() ?? '')?.toLocal(),
      merchant: json['Merchant'] is Map<String, dynamic> ? OrderMerchantInfo.fromJson(json['Merchant'] as Map<String, dynamic>) : null,
      items: (json['Items'] as List<dynamic>? ?? []).map((e) => PhysicalOrderItem.fromJson(e as Map<String, dynamic>)).toList(),
      shippingAddress: json['ShippingAddress'] is Map<String, dynamic>
          ? OrderShippingAddress.fromJson(json['ShippingAddress'] as Map<String, dynamic>)
          : null,
      shipments: (json['Shipments'] as List<dynamic>? ?? []).map((e) => ShipmentInfo.fromJson(e as Map<String, dynamic>)).toList(),
      payments: (json['Payments'] as List<dynamic>? ?? []).map((e) => PaymentInfo.fromJson(e as Map<String, dynamic>)).toList(),
      statusHistories: (json['StatusHistories'] as List<dynamic>? ?? [])
          .map((e) => OrderStatusHistoryEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
      printFiles: (json['PrintFiles'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(OrderPrintFile.fromJson)
          .toList(),
    );
  }

  PhysicalOrderItem? get primaryItem => items.isEmpty ? null : items.first;

  /// A design in this order asked for jasa edit.
  bool get hasEditService => items.any((i) => i.editServiceRequested);

  /// Has a produk via prompt or produk siap print (anything that isn't a
  /// ready-made product) — printed after ordering, so no instant courier.
  bool get isMadeToOrder => items.any((i) => i.product == null);

  /// Jasa edit at the price the store confirmed (the admin's benchmark until then), summed over the order's items (0 when none / not yet).
  int get editServiceTotal => items.fold(0, (sum, i) => sum + (i.editServiceFee ?? 0));

  /// Title + picture for a list row, covering all three ways an order is
  /// made: a marketplace product, a customer's own AI design, or a
  /// custom/manual order (named only in its notes, no picture).
  ///
  /// [customerUserId] is the ordering customer's User.Id. Older custom
  /// orders were saved with an unrelated placeholder AI model; a model whose
  /// job belongs to someone else is therefore treated as a custom order.
  OrderDisplay display({String? customerUserId}) {
    final item = primaryItem;
    final product = item?.product;
    if (product != null) {
      final thumb = product.thumbnailUrl;
      return OrderDisplay(
        kind: OrderKind.product,
        title: product.name,
        imageUrl: thumb != null && thumb.isNotEmpty ? thumb : null,
      );
    }

    final model = item?.aiModel;
    final owner = item?.aiOwnerUserId;
    final isOwnDesign = model != null &&
        (owner == null || customerUserId == null || owner.toLowerCase() == customerUserId.toLowerCase());
    // Non-product items are named after their category (same as the backend).
    if (isOwnDesign) {
      final preview = model.previewUrl;
      return OrderDisplay(
        kind: OrderKind.aiDesign,
        title: kItemCategoryPrompt,
        imageUrl: preview != null && preview.isNotEmpty ? preview : null,
      );
    }

    return const OrderDisplay(kind: OrderKind.custom, title: kItemCategoryPrintFile);
  }

  /// Main title of an order (list card, detail header): the product name
  /// (or its category for AI designs / print files), plus "+N lainnya" when
  /// the order holds more products. The order number is shown under it.
  String titleFor({String? customerUserId}) {
    final title = display(customerUserId: customerUserId).title;
    final others = items.length - 1;
    return others > 0 ? '$title +$others lainnya' : title;
  }

  bool get isPriced => (totalAmount ?? 0) > 0;

  /// e.g. "Diskon Membership Gold (10%)". The percentage is of the 3D
  /// products only, so it can't be read off the subtotal — the backend names it.
  String get tierDiscountLabel => discountLabel ?? 'Diskon Membership';

  bool get isPaid => payments.any((p) => p.isPaid);

  ShipmentInfo? get primaryShipment => shipments.isEmpty ? null : shipments.first;

  bool get isCompleted => status?.isCompleted == true;

  /// The courier delivered the parcel. Biteship's update also completes the
  /// order; one marked delivered by hand stays under Dikirim until confirmed.
  bool get isDelivered =>
      shipments.any((s) => !s.isPickup && (s.status.toUpperCase() == 'DELIVERED' || s.deliveredAt != null));

  /// Not rated yet, and the backend would take a rating: a courier parcel must
  /// have been delivered, a store pickup collected (see its ratingEligibility).
  bool get awaitsRating {
    if (!isPaid || rating != null) return false;
    if (tab == OrderTab.shipped) return isDelivered;
    return tab == OrderTab.review && (isDelivered || shipments.every((s) => s.isPickup));
  }

  bool get isCancelled => status?.name.toUpperCase() == 'CANCELLED';

  /// In a return: asked (RETURN_REQUESTED) or refunded (RETURNED).
  bool get isInReturn {
    final name = status?.name.toUpperCase();
    return name == 'RETURN_REQUESTED' || name == 'RETURNED';
  }

  /// The one status tab this order shows under (mirrors classifyOrderTab in
  /// the backend's OrderController). Completed orders are [OrderTab.review]
  /// until rated, then [OrderTab.completed].
  OrderTab get tab {
    if (isInReturn) return OrderTab.returns;
    if (isCancelled) return OrderTab.cancelled;
    if (isCompleted) return rating == null ? OrderTab.review : OrderTab.completed;
    if (!isPaid) return OrderTab.unpaid;
    // "Ambil di Toko" is never "Dikirim": it waits under Dikemas (ready = "Siap
    // diambil") until the store marks it collected, which completes it.
    if (primaryShipment?.isPickup == true) return OrderTab.packing;
    final shipmentStatus = primaryShipment?.status.toUpperCase();
    if (shipmentStatus == 'SHIPPED' || shipmentStatus == 'IN_TRANSIT' || shipmentStatus == 'DELIVERED') {
      return OrderTab.shipped;
    }
    return OrderTab.packing;
  }

  /// Readable status for the list card and detail pill.
  String get statusLabel {
    if (status?.name.toUpperCase() == 'RETURNED') return 'Dikembalikan';
    if (isInReturn) return 'Pengembalian';
    if (awaitingMerchantConfirmation && !isPaid && !isCancelled) return 'Menunggu Konfirmasi';
    return switch (tab) {
      OrderTab.review => 'Selesai',
      final t => t.label,
    };
  }
}

/// "Service Charge (5%)" / "Service Charge (2,5%)" — the label of the
/// service-charge row (its PPN included in the amount).
String serviceChargeLabelFor(double percent) {
  if (percent <= 0) return 'Service Charge';
  final pct = percent == percent.roundToDouble()
      ? percent.round().toString()
      : percent.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceAll('.', ',');
  return 'Service Charge ($pct%)';
}

/// Shipment.Status buckets in words (same as api-meshy utils/trackingText).
String shipmentStatusLabelFor(String status) => switch (status.toUpperCase()) {
      'PENDING' => 'Menunggu kurir',
      'SHIPPED' => 'Sudah dijemput kurir',
      'IN_TRANSIT' => 'Dalam perjalanan',
      'DELIVERED' => 'Sudah diterima',
      'CANCELLED' => 'Dibatalkan',
      'RETURNED' => 'Dikembalikan ke toko',
      _ => status,
    };

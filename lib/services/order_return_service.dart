import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import '../models/physical_order.dart' show ReturnDeduction;
import 'api_client.dart';
import 'api_config.dart';
import 'invoice_service.dart' show InvoiceFile;
import 'shipment_tracking_service.dart' show ShipmentTrackingResult;
import '../models/tracking_event.dart';

/// What the "Ajukan Pengembalian" form offers (from the backend).
class ReturnOptions {
  final List<String> reasons;

  /// The reason that needs no photo ("Barang tidak diterima").
  final String? noPhotoReason;
  final int maxPhotos;
  final int windowDays;

  /// Days to send the item back once the store approves.
  final int shipBackDays;

  const ReturnOptions({required this.reasons, this.noPhotoReason, this.maxPhotos = 5, this.windowDays = 7, this.shipBackDays = 7});
}

/// What would come back to the customer (GET /orders/:id/return-preview):
/// paid without shipping, minus the admin's cuts. Shipping is never refunded.
class ReturnPreview {
  final int paidAmount;
  final List<ReturnDeduction> deductions;
  final int refundAmount;

  const ReturnPreview({required this.paidAmount, required this.deductions, required this.refundAmount});
}

/// The courier Petope picks for the parcel back (cheapest that takes drop off
/// at an agent) and what it does to the refund — shown before booking.
class ReturnShippingQuote {
  final String courierName;
  final String? courierServiceName;
  final String? duration;
  final int shippingCost;
  final int paidAmount;
  final int refundAmount;
  final String? storeName;
  final String? storeAddress;

  const ReturnShippingQuote({
    required this.courierName,
    this.courierServiceName,
    this.duration,
    required this.shippingCost,
    required this.paidAmount,
    required this.refundAmount,
    this.storeName,
    this.storeAddress,
  });

  String get courierLabel => [courierName, if (courierServiceName != null && courierServiceName!.isNotEmpty) courierServiceName!].join(' ');
}

/// A photo picked for a return request.
class ReturnPhoto {
  final Uint8List bytes;
  final String fileName;

  const ReturnPhoto({required this.bytes, required this.fileName});
}

/// Pengembalian (retur): the customer asks from the order detail; the store
/// approves or rejects it and Petope refunds (see api-meshy OrderReturnController).
class OrderReturnService {
  OrderReturnService._();

  static Uri _uri(String path) => Uri.parse('${ApiConfig.baseUrl}$path');

  /// The return's photo (needs the Bearer token).
  static String imageUrl(String returnId, String imageId) => '${ApiConfig.baseUrl}/order-returns/$returnId/images/$imageId';

  static Future<ReturnOptions> options({required String token}) async {
    http.Response res;
    try {
      res = await http
          .get(_uri('/order-returns/reasons'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final data = decodeApiResponse(res)['data'] as Map<String, dynamic>? ?? {};
    return ReturnOptions(
      reasons: (data['Reasons'] as List<dynamic>? ?? []).map((e) => e.toString()).toList(),
      noPhotoReason: data['NoPhotoReason']?.toString(),
      maxPhotos: data['MaxPhotos'] is int ? data['MaxPhotos'] as int : 5,
      windowDays: data['WindowDays'] is int ? data['WindowDays'] as int : 7,
      shipBackDays: data['ShipBackDays'] is int ? data['ShipBackDays'] as int : 7,
    );
  }

  static Future<ReturnPreview> preview({required String token, required String orderId}) async {
    http.Response res;
    try {
      res = await http
          .get(_uri('/orders/$orderId/return-preview'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final data = decodeApiResponse(res)['data'] as Map<String, dynamic>? ?? {};
    int money(dynamic v) => double.tryParse('${v ?? ''}')?.round() ?? 0;
    return ReturnPreview(
      paidAmount: money(data['PaidAmount']),
      deductions: ReturnDeduction.listFrom(data['Deductions']),
      refundAmount: money(data['RefundAmount']),
    );
  }

  static int _money(dynamic v) => double.tryParse('${v ?? ''}')?.round() ?? 0;

  /// Courier and cost of a resi retur, before booking it.
  static Future<ReturnShippingQuote> shippingQuote({required String token, required String returnId}) async {
    http.Response res;
    try {
      res = await http
          .get(_uri('/order-returns/$returnId/return-shipping-quote'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final data = decodeApiResponse(res, fallbackMessage: 'Gagal memuat ongkir retur.')['data'] as Map<String, dynamic>? ?? {};
    final dest = data['Destination'] is Map<String, dynamic> ? data['Destination'] as Map<String, dynamic> : const <String, dynamic>{};
    return ReturnShippingQuote(
      courierName: data['CourierName']?.toString() ?? '-',
      courierServiceName: data['CourierServiceName']?.toString(),
      duration: data['Duration']?.toString(),
      shippingCost: _money(data['ShippingCost']),
      paidAmount: _money(data['PaidAmount']),
      refundAmount: _money(data['RefundAmount']),
      storeName: dest['Name']?.toString(),
      storeAddress: dest['Address']?.toString(),
    );
  }

  /// Issues the resi retur (Biteship, drop off at an agent) → the backend's message.
  static Future<String> bookShipping({required String token, required String returnId}) async {
    http.Response res;
    try {
      res = await http
          .post(_uri('/order-returns/$returnId/book-shipping'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 45));
    } catch (_) {
      throw ApiException('Gagal menerbitkan resi retur. Periksa koneksi kamu, lalu muat ulang pesanan sebelum mencoba lagi.');
    }
    final decoded = decodeApiResponse(res, fallbackMessage: 'Gagal menerbitkan resi retur.');
    return decoded['message']?.toString() ?? 'Resi retur diterbitkan';
  }

  /// The resi retur's journey (oldest first), like an order's "Lacak Paket".
  static Future<ShipmentTrackingResult> tracking({required String token, required String returnId}) async {
    http.Response res;
    try {
      res = await http
          .get(_uri('/order-returns/$returnId/tracking'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final data = decodeApiResponse(res, fallbackMessage: 'Gagal memuat lacak resi retur.')['data'] as Map<String, dynamic>? ?? {};
    return ShipmentTrackingResult(
      status: data['status']?.toString() ?? 'PENDING',
      statusLabel: data['statusLabel']?.toString(),
      history: (data['history'] as List<dynamic>? ?? []).whereType<Map<String, dynamic>>().map(TrackingEvent.fromJson).toList(),
    );
  }

  /// The resi retur label (PDF), shown in-app by InvoiceScreen.
  static Future<InvoiceFile> label({required String token, required String returnId}) async {
    http.Response res;
    try {
      res = await http
          .get(_uri('/order-returns/$returnId/label'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final bytes = res.bodyBytes;
    final isPdf = bytes.length > 4 && String.fromCharCodes(bytes.take(4)) == '%PDF';
    if (res.statusCode != 200 || !isPdf) {
      decodeApiResponse(res, fallbackMessage: 'Gagal memuat label resi retur.');
      throw ApiException('Gagal memuat label resi retur.');
    }
    final name = RegExp(r'filename="([^"/\\]+)"').firstMatch(res.headers['content-disposition'] ?? '')?.group(1);
    return InvoiceFile(fileName: name ?? 'Resi-Retur-Petope.pdf', bytes: bytes);
  }

  /// The customer sent the item back: courier + resi.
  static Future<String> shipBack({
    required String token,
    required String returnId,
    required String courier,
    required String trackingNumber,
  }) async {
    http.Response res;
    try {
      res = await http
          .post(
            _uri('/order-returns/$returnId/ship-back'),
            headers: {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'},
            body: jsonEncode({'Courier': courier.trim(), 'TrackingNumber': trackingNumber.trim()}),
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException('Gagal menyimpan resi. Periksa koneksi kamu.');
    }
    final decoded = decodeApiResponse(res, fallbackMessage: 'Gagal menyimpan resi pengembalian.');
    return decoded['message']?.toString() ?? 'Resi pengembalian tersimpan';
  }

  static Future<String> submit({
    required String token,
    required String orderId,
    required String reason,
    required String description,
    List<ReturnPhoto> photos = const [],
  }) async {
    http.Response res;
    try {
      final request = http.MultipartRequest('POST', _uri('/orders/$orderId/return'))
        ..headers['Authorization'] = 'Bearer $token'
        ..fields['Reason'] = reason
        ..fields['Description'] = description.trim();
      for (final p in photos) {
        final ext = p.fileName.toLowerCase().split('.').last;
        final subtype = ext == 'png' ? 'png' : (ext == 'webp' ? 'webp' : 'jpeg');
        request.files.add(http.MultipartFile.fromBytes('photos', p.bytes, filename: p.fileName, contentType: MediaType('image', subtype)));
      }
      final streamed = await request.send().timeout(const Duration(minutes: 2));
      res = await http.Response.fromStream(streamed);
    } catch (_) {
      throw ApiException('Gagal mengirim pengajuan. Periksa koneksi kamu.');
    }
    final decoded = decodeApiResponse(res, fallbackMessage: 'Gagal mengirim pengajuan pengembalian.');
    return decoded['message']?.toString() ?? 'Pengajuan pengembalian dikirim';
  }
}

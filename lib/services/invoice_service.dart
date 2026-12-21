import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'api_config.dart';

/// An invoice PDF held in the app.
class InvoiceFile {
  final String fileName;
  final Uint8List bytes;

  const InvoiceFile({required this.fileName, required this.bytes});
}

/// Downloads an order's invoice PDF inside the app (shown by InvoiceScreen) —
/// no browser, so no backend address is ever shown.
///
/// Works for both physical orders and AI-token purchases (both are rows in
/// the backend's Orders table); the backend decides who may see which.
class InvoiceService {
  InvoiceService._();

  static Future<InvoiceFile> download({required String token, required String orderId}) async {
    http.Response res;
    try {
      res = await http
          .get(Uri.parse('${ApiConfig.baseUrl}/orders/$orderId/invoice'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final bytes = res.bodyBytes;
    final isPdf = bytes.length > 4 && String.fromCharCodes(bytes.take(4)) == '%PDF';
    if (res.statusCode != 200 || !isPdf) {
      decodeApiResponse(res, fallbackMessage: 'Gagal memuat invoice.');
      throw ApiException('Gagal memuat invoice.');
    }
    // attachment; filename="Invoice-ORD-….pdf"
    final name = RegExp(r'filename="([^"/\\]+)"').firstMatch(res.headers['content-disposition'] ?? '')?.group(1);
    return InvoiceFile(fileName: name ?? 'Invoice-Petope.pdf', bytes: bytes);
  }
}

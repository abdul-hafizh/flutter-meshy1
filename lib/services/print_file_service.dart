import 'dart:typed_data';

import 'package:image_picker/image_picker.dart' show XFile;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'api_client.dart';
import 'api_config.dart';

/// A reference photo picked to send with a print file.
class ReferenceImage {
  final Uint8List bytes;
  final String fileName;

  const ReferenceImage({required this.bytes, required this.fileName});
}

/// Ready-to-print files (STL/OBJ/3MF/STEP) a customer sends a store from the
/// chat. Uploaded to Petope's own server (`/print-files`), which also posts
/// the file card into the chat; the store then makes the order manually.
class PrintFileService {
  PrintFileService._();

  static const allowedExtensions = ['stl', 'obj', '3mf', 'step', 'stp'];
  /// Same as the backend (PrintFileController): up to 5 GB, streamed from
  /// storage — never read into memory. Not shown to the customer.
  static const maxBytes = 5 * 1024 * 1024 * 1024;

  /// Gambar referensi per file (the backend's limit).
  static const maxImages = 5;

  /// The file's preview image — a 3MF's own thumbnail or drawn by the backend (needs the Bearer token).
  static String previewUrl(String printFileId) => '${ApiConfig.baseUrl}/print-files/$printFileId/preview';

  /// A reference photo (needs the Bearer token).
  static String imageUrl(String printFileId, String imageId) => '${ApiConfig.baseUrl}/print-files/$printFileId/images/$imageId';

  static Uri _uri(String path) => Uri.parse('${ApiConfig.baseUrl}$path');

  /// Material names from the admin's price master (PLA, ABS/PETG, TPU, …).
  static Future<List<String>> materials({required String token}) async {
    http.Response res;
    try {
      res = await http
          .get(_uri('/price-master/materials'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final decoded = decodeApiResponse(res);
    return (decoded['data'] as List<dynamic>? ?? [])
        .map((e) => (e as Map<String, dynamic>)['Name']?.toString() ?? '')
        .where((n) => n.isNotEmpty)
        .toList();
  }

  static Future<String> send({
    required String token,
    required String merchantId,
    required XFile file,
    required int fileSize,
    required String fileName,
    String? materialName,
    int quantity = 1,
    String? notes,
    bool editService = false,
    List<ReferenceImage> images = const [],
  }) async {
    http.Response res;
    try {
      final request = http.MultipartRequest('POST', _uri('/print-files'))
        ..headers['Authorization'] = 'Bearer $token'
        ..fields['MerchantId'] = merchantId
        ..fields['Quantity'] = '$quantity'
        // Streamed from storage: a file of several GB never sits in memory.
        ..files.add(http.MultipartFile(
          'file',
          file.openRead(),
          fileSize,
          filename: fileName,
          contentType: MediaType('application', 'octet-stream'),
        ));
      if (materialName != null && materialName.isNotEmpty) request.fields['MaterialName'] = materialName;
      if (notes != null && notes.trim().isNotEmpty) request.fields['Notes'] = notes.trim();
      if (editService) request.fields['EditService'] = 'true';
      for (final img in images) {
        final ext = img.fileName.toLowerCase().split('.').last;
        final subtype = ext == 'png' ? 'png' : (ext == 'webp' ? 'webp' : 'jpeg');
        request.files.add(http.MultipartFile.fromBytes('images', img.bytes, filename: img.fileName, contentType: MediaType('image', subtype)));
      }
      // A large file on a slow connection takes long — allow it.
      final streamed = await request.send().timeout(const Duration(hours: 3));
      res = await http.Response.fromStream(streamed);
    } catch (e) {
      throw ApiException('Gagal mengunggah file. Periksa koneksi kamu. (${e.runtimeType})');
    }
    // Not our JSON (e.g. the web server refused it before the backend saw it): show the code.
    if (!res.body.trimLeft().startsWith('{')) {
      throw ApiException('Server menolak file (kode ${res.statusCode}). Hubungi admin.');
    }
    final decoded = decodeApiResponse(res, fallbackMessage: 'Gagal mengirim file cetak.');
    return decoded['message']?.toString() ?? 'File cetak terkirim ke toko';
  }

  /// The whole file record (GET /print-files/:id): Estimate (see [estimate])
  /// and AutoOrder — buying an STL/3MF straight away: Available, Pending,
  /// Reason, Subtotal (before PPN), State NEW / IN_CART / ORDERED / QUOTED.
  static Future<Map<String, dynamic>?> details({required String token, required String printFileId}) async {
    try {
      final res = await http
          .get(_uri('/print-files/$printFileId'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
      final data = decodeApiResponse(res)['data'];
      return data is Map<String, dynamic> ? data : null;
    } catch (_) {
      return null;
    }
  }

  /// Puts the customer's STL/3MF in the cart at its automatic price (the same
  /// line again if it's already there) → its cart line id, for checkout.
  static Future<({String message, String cartItemId, int? count})> addToCart({
    required String token,
    required String printFileId,
  }) async {
    http.Response res;
    try {
      res = await http
          .post(_uri('/print-files/$printFileId/cart'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    final decoded = decodeApiResponse(res, fallbackMessage: 'Gagal memasukkan file ke keranjang.');
    final data = decoded['data'] is Map<String, dynamic> ? decoded['data'] as Map<String, dynamic> : const <String, dynamic>{};
    final id = data['CartItemId']?.toString();
    if (id == null || id.isEmpty) throw ApiException('Gagal memasukkan file ke keranjang.');
    final count = data['count'];
    return (
      message: decoded['message']?.toString() ?? 'File dimasukkan ke keranjang',
      cartItemId: id,
      count: count is num ? count.toInt() : null,
    );
  }

  /// The file's automatic estimate (GET /print-files/:id → Estimate): Status
  /// PENDING / DONE / FAILED / UNSUPPORTED / TOO_LARGE, size in mm, grams and the
  /// price per material. Null when it can't be loaded.
  static Future<Map<String, dynamic>?> estimate({required String token, required String printFileId}) async {
    try {
      final res = await http
          .get(_uri('/print-files/$printFileId'), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 20));
      final data = decodeApiResponse(res)['data'];
      final e = data is Map<String, dynamic> ? data['Estimate'] : null;
      return e is Map<String, dynamic> ? e : null;
    } catch (_) {
      return null;
    }
  }

  static String sizeLabel(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2).replaceAll('.', ',')} GB';
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} MB';
    return '${(bytes / 1024).ceil()} KB';
  }
}

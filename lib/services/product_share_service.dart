import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' show Rect;
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';

import '../models/product.dart';
import 'api_config.dart';

/// Shares a product through the phone's share sheet (WhatsApp chat or status,
/// Instagram, Facebook, Telegram, …): its photo with the name, price and
/// where to get the app as the caption.
class ProductShareService {
  ProductShareService._();

  static const _appUrl = 'https://play.google.com/store/apps/details?id=com.petope.app';

  static String caption(Product product, {ProductVariant? variant}) => [
        variant == null ? product.productName : '${product.productName} (${variant.name})',
        variant?.priceLabel ?? product.priceLabel,
        if (product.sellerName?.isNotEmpty == true) 'Toko: ${product.sellerName}',
        '',
        'Beli di aplikasi Petope:',
        _appUrl,
      ].join('\n');

  /// [photoPath]: the photo to share (null = text only). [origin]: the share
  /// button's place on screen (iPad needs it). Returns false when the photo
  /// couldn't be loaded and only the text was shared.
  static Future<bool> share(Product product, {ProductVariant? variant, String? photoPath, Rect? origin}) async {
    final photo = photoPath == null ? null : await _photo(photoPath);
    await SharePlus.instance.share(ShareParams(
      text: caption(product, variant: variant),
      subject: product.productName,
      files: photo == null ? null : [XFile.fromData(photo.bytes, mimeType: photo.mime)],
      fileNameOverrides: photo == null ? null : ['petope-produk.${photo.extension}'],
      sharePositionOrigin: origin,
    ));
    return photoPath == null || photo != null;
  }

  static Future<({Uint8List bytes, String mime, String extension})?> _photo(String path) async {
    try {
      final res = await http.get(Uri.parse(ApiConfig.assetUrl(path))).timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      final bytes = res.bodyBytes;
      if (bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) return (bytes: bytes, mime: 'image/jpeg', extension: 'jpg');
      if (bytes.length > 3 && bytes[0] == 0x89 && bytes[1] == 0x50) return (bytes: bytes, mime: 'image/png', extension: 'png');
      // WebP and the like: not every app takes them as a photo.
      final codec = await ui.instantiateImageCodec(bytes);
      final image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      codec.dispose();
      return png == null ? null : (bytes: png.buffer.asUint8List(), mime: 'image/png', extension: 'png');
    } catch (_) {
      return null;
    }
  }
}

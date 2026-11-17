import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'api_config.dart';

/// One active entry of the admin's Master Syarat & Ketentuan.
class TermsEntry {
  final String title;
  final String content;

  const TermsEntry({required this.title, required this.content});

  factory TermsEntry.fromJson(Map<String, dynamic> json) =>
      TermsEntry(title: json['Title']?.toString() ?? '', content: json['Content']?.toString() ?? '');
}

class TermsService {
  TermsService._();

  /// Disclaimer shown when ordering a prompt design or a ready-to-print file without jasa edit.
  static const placementNoEditService = 'NO_EDIT_SERVICE';

  static final Map<String, List<TermsEntry>> _cache = {};

  /// The active terms for a placement (cached for the session — they rarely change).
  static Future<List<TermsEntry>> active({required String token, required String placement}) async {
    final cached = _cache[placement];
    if (cached != null) return cached;
    final res = await http
        .get(
          Uri.parse('${ApiConfig.baseUrl}/terms-conditions/active').replace(queryParameters: {'placement': placement}),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 15));
    final data = decodeApiResponse(res)['data'] as List<dynamic>? ?? [];
    return _cache[placement] = data.whereType<Map<String, dynamic>>().map(TermsEntry.fromJson).toList();
  }
}

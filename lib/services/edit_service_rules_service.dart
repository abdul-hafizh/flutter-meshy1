import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'api_config.dart';

/// Aturan Jasa Edit (set by the admin): per kategori produk and colour type,
/// whether "Gunakan jasa edit" must be ticked. The server enforces it too.
class EditServiceRules {
  /// kategori ('PROMPT' | 'PRINT_FILE') → colour type ('SINGLE' | 'MULTI') → required.
  final Map<String, Map<String, bool>> _rules;

  /// The admin's fixed jasa edit price for one prompt design / one
  /// ready-to-print file (before PPN); 0 = not set (or not loaded).
  final int promptFee;
  final int printFileFee;

  const EditServiceRules._(this._rules, {this.promptFee = 0, this.printFileFee = 0});

  /// Until the admin's rules load (or if they can't): multicolour requires jasa edit.
  static const fallback = EditServiceRules._({
    'PROMPT': {'SINGLE': false, 'MULTI': true},
    'PRINT_FILE': {'SINGLE': false, 'MULTI': true},
  });

  factory EditServiceRules.fromJson(Map<String, dynamic> json) {
    Map<String, bool> colors(String category) {
      final c = json[category];
      final fb = fallback._rules[category]!;
      if (c is! Map) return fb;
      return {for (final k in fb.keys) k: c[k] is bool ? c[k] as bool : fb[k]!};
    }

    int fee(String key) {
      final v = json[key];
      return v is num && v > 0 ? v.round() : 0;
    }

    return EditServiceRules._(
      {'PROMPT': colors('PROMPT'), 'PRINT_FILE': colors('PRINT_FILE')},
      promptFee: fee('PromptFee'),
      printFileFee: fee('PrintFileFee'),
    );
  }

  bool requiredFor(String category, String? colorType) => colorType != null && (_rules[category]?[colorType] ?? false);

  /// A ready-to-print file's colour type: a .3mf counts as multicolour.
  static String printFileColorType(String? fileName) =>
      (fileName ?? '').toLowerCase().endsWith('.3mf') ? 'MULTI' : 'SINGLE';
}

class EditServiceRulesService {
  EditServiceRulesService._();

  static Future<EditServiceRules> fetch({required String token}) async {
    final res = await http
        .get(Uri.parse('${ApiConfig.baseUrl}/system/edit-service-rules'), headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 15));
    final data = decodeApiResponse(res)['data'];
    return data is Map<String, dynamic> ? EditServiceRules.fromJson(data) : EditServiceRules.fallback;
  }
}

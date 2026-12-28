import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'api_client.dart';
import 'api_config.dart';

/// One section of the admin's Persetujuan Customer.
class AgreementSection {
  final String id;
  final String title;
  final String content;

  const AgreementSection({required this.id, required this.title, required this.content});

  factory AgreementSection.fromJson(Map<String, dynamic> json) => AgreementSection(
        id: json['Id']?.toString() ?? '',
        title: json['Title']?.toString() ?? '',
        content: json['Content']?.toString() ?? '',
      );
}

/// Whether the customer still has to agree before entering the app.
class AgreementStatus {
  final bool required;

  /// Identifies the exact text shown — sent back when agreeing.
  final String? hash;
  final List<AgreementSection> sections;

  /// They agreed to an older text before (the admin changed it since).
  final bool isUpdate;

  const AgreementStatus({required this.required, this.hash, this.sections = const [], this.isUpdate = false});

  static const notRequired = AgreementStatus(required: false);

  factory AgreementStatus.fromJson(Map<String, dynamic> json) => AgreementStatus(
        required: json['Required'] == true,
        hash: json['Hash']?.toString(),
        sections: (json['Sections'] as List<dynamic>? ?? []).whereType<Map<String, dynamic>>().map(AgreementSection.fromJson).toList(),
        isUpdate: json['IsUpdate'] == true,
      );
}

/// Persetujuan Customer: read and agree to the admin's terms before entering
/// the app (customers only — the backend answers "not required" for sellers).
class CustomerAgreementService {
  CustomerAgreementService._();

  static Future<AgreementStatus> status({required String token}) async {
    final res = await http
        .get(Uri.parse('${ApiConfig.baseUrl}/customer-agreements/status'), headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 15));
    // An older backend without the feature: nothing to agree to.
    if (res.statusCode == 404) return AgreementStatus.notRequired;
    final data = decodeApiResponse(res)['data'];
    return data is Map<String, dynamic> ? AgreementStatus.fromJson(data) : AgreementStatus.notRequired;
  }

  /// Records the agreement (who, when, the text agreed to, the device).
  static Future<void> accept({required String token, required String hash}) async {
    String? version;
    try {
      final info = await PackageInfo.fromPlatform();
      version = info.buildNumber.isEmpty ? info.version : '${info.version}+${info.buildNumber}';
    } catch (_) {
      version = null;
    }
    final res = await http
        .post(
          Uri.parse('${ApiConfig.baseUrl}/customer-agreements/accept'),
          headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
          body: jsonEncode({
            'Hash': hash,
            'Agreed': true,
            'ScrolledToEnd': true,
            'Platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
            'AppVersion': version,
          }),
        )
        .timeout(const Duration(seconds: 15));
    decodeApiResponse(res, fallbackMessage: 'Gagal menyimpan persetujuan, coba lagi.');
  }
}

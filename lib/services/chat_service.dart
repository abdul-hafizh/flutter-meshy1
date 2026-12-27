import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:mime/mime.dart';

import '../models/chat.dart';
import '../models/merchant.dart';
import 'api_client.dart';
import 'api_config.dart';

class ChatChannelInfo {
  final String channelId;

  /// The physical order tied to this chat, when it was opened for an AI
  /// design (the backend creates/reuses it when a store is picked).
  final String? orderId;
  final ChatChannel? channel;

  const ChatChannelInfo({required this.channelId, this.orderId, this.channel});

  factory ChatChannelInfo.fromJson(Map<String, dynamic> json) {
    final orderId = json['orderId']?.toString();
    return ChatChannelInfo(
      channelId: json['channelId']?.toString() ?? '',
      orderId: orderId != null && orderId.isNotEmpty ? orderId : null,
      channel: json['channel'] is Map ? ChatChannel.fromJson(Map<String, dynamic>.from(json['channel'] as Map)) : null,
    );
  }
}

/// Petope's own chat API (api-meshy /api/chat). Every call needs the
/// signed-in user's token. Live updates come from [ChatController]'s socket.
class ChatService {
  ChatService._();

  /// Same limits the server checks (api-meshy chatFiles.js).
  static const maxFileBytes = 25 * 1024 * 1024;
  static const maxText = 4000;
  static const maxAttachments = 10;
  static const fileExtensions = [
    'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif',
    'mp4', 'm4v', 'mov', '3gp', 'webm',
    'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'zip', 'rar', '7z', 'txt', 'csv',
  ];

  static Uri _uri(String path, [Map<String, String>? query]) => Uri.parse('${ApiConfig.baseUrl}$path').replace(queryParameters: query);

  static Map<String, String> _headers(String token) => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      };

  static Future<Map<String, dynamic>> _send(Future<http.Response> Function() call, {Duration timeout = const Duration(seconds: 30)}) async {
    http.Response res;
    try {
      res = await call().timeout(timeout);
    } catch (_) {
      throw ApiException('Tidak dapat terhubung ke server. Periksa koneksi kamu.');
    }
    return decodeApiResponse(res);
  }

  static Future<List<Merchant>> listMerchants({required String token}) async {
    final decoded = await _send(() => http.get(_uri('/chat/merchants'), headers: _headers(token)));
    final list = decoded['data'] as List<dynamic>? ?? [];
    return list.map((e) => Merchant.fromJson(e as Map<String, dynamic>)).toList();
  }

  static Future<ChatChannelInfo> createOrGetChannel({
    required String token,
    required String merchantId,
    String? jobId,
    String? previewUrl,
    String? prompt,
  }) async {
    final decoded = await _send(() => http.post(
          _uri('/chat/channel'),
          headers: _headers(token),
          body: jsonEncode({'merchantId': merchantId, 'jobId': jobId, 'previewUrl': previewUrl, 'prompt': prompt}),
        ));
    return ChatChannelInfo.fromJson(decoded['data'] as Map<String, dynamic>);
  }

  static Future<({List<ChatChannel> channels, bool hasMore})> listChannels({required String token, int offset = 0, int limit = 30}) async {
    final decoded = await _send(() => http.get(_uri('/chat/channels', {'offset': '$offset', 'limit': '$limit'}), headers: _headers(token)));
    final data = decoded['data'] as Map<String, dynamic>;
    return (
      channels: (data['channels'] as List<dynamic>? ?? []).map((e) => ChatChannel.fromJson(e as Map<String, dynamic>)).toList(),
      hasMore: data['hasMore'] == true,
    );
  }

  static Future<ChatChannel> getChannel({required String token, required String channelId}) async {
    final decoded = await _send(() => http.get(_uri('/chat/channels/$channelId'), headers: _headers(token)));
    return ChatChannel.fromJson(decoded['data'] as Map<String, dynamic>);
  }

  static Future<int> unreadTotal({required String token}) async {
    final decoded = await _send(() => http.get(_uri('/chat/unread'), headers: _headers(token)));
    return ((decoded['data'] as Map?)?['totalUnread'] as num?)?.toInt() ?? 0;
  }

  /// [before]: older than that seq; [after]: newer (catching up). Oldest first.
  static Future<MessagePage> listMessages({required String token, required String channelId, int? before, int? after, int limit = 30}) async {
    final decoded = await _send(() => http.get(
          _uri('/chat/channels/$channelId/messages', {
            'limit': '$limit',
            if (before != null) 'before': '$before',
            if (after != null) 'after': '$after',
          }),
          headers: _headers(token),
        ));
    final data = decoded['data'] as Map<String, dynamic>;
    return MessagePage(
      (data['messages'] as List<dynamic>? ?? []).map((e) => ChatMessage.fromJson(e as Map<String, dynamic>)).toList(),
      data['hasMore'] == true,
    );
  }

  static Future<ChatMessage> sendMessage({
    required String token,
    required String channelId,
    String text = '',
    List<ChatAttachment> attachments = const [],
    String? quotedMessageId,
    String? clientId,
  }) async {
    final decoded = await _send(() => http.post(
          _uri('/chat/channels/$channelId/messages'),
          headers: _headers(token),
          body: jsonEncode({
            'text': text,
            'attachments': attachments.map((a) => a.toSend()).toList(),
            'quotedMessageId': ?quotedMessageId,
            'clientId': ?clientId,
          }),
        ));
    return ChatMessage.fromJson(decoded['data'] as Map<String, dynamic>);
  }

  static Future<ChatMessage> editMessage({required String token, required String messageId, required String text}) async {
    final decoded = await _send(() => http.patch(_uri('/chat/messages/$messageId'), headers: _headers(token), body: jsonEncode({'text': text})));
    return ChatMessage.fromJson(decoded['data'] as Map<String, dynamic>);
  }

  static Future<ChatMessage> deleteMessage({required String token, required String messageId}) async {
    final decoded = await _send(() => http.delete(_uri('/chat/messages/$messageId'), headers: _headers(token)));
    return ChatMessage.fromJson(decoded['data'] as Map<String, dynamic>);
  }

  static Future<void> markRead({required String token, required String channelId}) async {
    await _send(() => http.post(_uri('/chat/channels/$channelId/read'), headers: _headers(token)));
  }

  /// Uploads a photo/video/document for this chat (streamed from storage);
  /// the returned attachment goes into [sendMessage].
  static Future<ChatAttachment> uploadFile({
    required String token,
    required String channelId,
    required String fileName,
    required int size,
    required Stream<List<int>> stream,
  }) async {
    final mime = lookupMimeType(fileName) ?? 'application/octet-stream';
    final request = http.MultipartRequest('POST', _uri('/chat/channels/$channelId/files'))
      ..headers['Authorization'] = 'Bearer $token'
      ..files.add(http.MultipartFile('file', stream, size, filename: fileName, contentType: MediaType.parse(mime)));
    final decoded = await _send(() async => http.Response.fromStream(await request.send()), timeout: const Duration(minutes: 5));
    return ChatAttachment(Map<String, dynamic>.from(decoded['data'] as Map));
  }

  /// Why this file can't be sent, or null if it can.
  static String? fileProblem(String fileName, int size) {
    final dot = fileName.lastIndexOf('.');
    final ext = dot >= 0 ? fileName.substring(dot + 1).toLowerCase() : '';
    if (!fileExtensions.contains(ext)) return 'Jenis file .${ext.isEmpty ? '?' : ext} tidak didukung.';
    if (size > maxFileBytes) return 'Ukuran file maksimal 25 MB.';
    if (size <= 0) return 'File kosong.';
    return null;
  }
}

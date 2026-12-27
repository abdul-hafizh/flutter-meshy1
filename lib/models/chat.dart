// Petope chat (api-meshy /api/chat) — what the API and the socket send.

import '../services/api_config.dart';

bool sameUserId(String? a, String? b) => a != null && b != null && a.toLowerCase() == b.toLowerCase();

DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();
int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

/// An attachment keeps the raw map (cards read their own fields from it, as
/// they did with Stream's extraData) plus typed getters for files.
class ChatAttachment {
  final Map<String, dynamic> data;

  const ChatAttachment(this.data);

  String get type => data['type']?.toString() ?? '';
  bool get isFile => type == 'IMAGE' || type == 'VIDEO' || type == 'FILE';
  String? get fileId => data['fileId']?.toString();
  String get fileName => data['fileName']?.toString() ?? 'file';
  int get size => _int(data['size']);
  int? get width => data['width'] is num ? (data['width'] as num).toInt() : null;
  int? get height => data['height'] is num ? (data['height'] as num).toInt() : null;

  /// Signed links, relative to the API origin.
  String? get url => _abs(data['path'] ?? data['url']);
  String? get thumbUrl => _abs(data['thumbPath'] ?? data['thumbUrl']) ?? (type == 'IMAGE' ? url : null);

  static String? _abs(Object? p) {
    final s = p?.toString();
    return s == null || s.isEmpty ? null : ApiConfig.assetUrl(s);
  }

  /// What the API takes back when sending (the server rebuilds the rest).
  Map<String, dynamic> toSend() => isFile ? {'type': type, 'fileId': fileId} : data;
}

class QuotedMessage {
  final String id;
  final String senderId;
  final String text;
  final String? attachmentType;
  final String? attachmentName;
  final String? thumbUrl;
  final bool deleted;

  const QuotedMessage({
    required this.id,
    required this.senderId,
    required this.text,
    this.attachmentType,
    this.attachmentName,
    this.thumbUrl,
    this.deleted = false,
  });

  factory QuotedMessage.fromJson(Map<String, dynamic> j) => QuotedMessage(
        id: j['id']?.toString() ?? '',
        senderId: j['senderId']?.toString() ?? '',
        text: j['text']?.toString() ?? '',
        attachmentType: j['attachmentType']?.toString(),
        attachmentName: j['attachmentName']?.toString(),
        thumbUrl: j['thumbUrl'] == null ? null : ApiConfig.assetUrl(j['thumbUrl'].toString()),
        deleted: j['deleted'] == true,
      );

  factory QuotedMessage.of(ChatMessage m) => QuotedMessage(
        id: m.id,
        senderId: m.senderId,
        text: m.text,
        attachmentType: m.attachments.isEmpty ? null : m.attachments.first.type,
        attachmentName: m.attachments.isEmpty ? null : m.attachments.first.fileName,
        thumbUrl: m.attachments.isEmpty ? null : m.attachments.first.thumbUrl,
      );
}

enum SendState { sent, sending, failed }

class ChatMessage {
  final String id;
  final int seq;
  final String channelId;
  final String senderId;
  final String text;
  final List<ChatAttachment> attachments;
  final QuotedMessage? quotedMessage;
  final String? clientId;
  final DateTime createdAt;
  final DateTime? editedAt;
  final DateTime? deletedAt;

  /// Local only: an optimistic message still on its way, or one that failed.
  final SendState state;

  const ChatMessage({
    required this.id,
    required this.seq,
    required this.channelId,
    required this.senderId,
    required this.text,
    required this.attachments,
    required this.createdAt,
    this.quotedMessage,
    this.clientId,
    this.editedAt,
    this.deletedAt,
    this.state = SendState.sent,
  });

  bool get isDeleted => deletedAt != null;
  bool get isPending => state != SendState.sent;

  /// Cards only the server posts — they can't be edited or deleted.
  bool get hasServerCard => attachments.any((a) => const {'ORDER_QUOTE', 'CUSTOM_QUOTE', 'PRINT_FILE'}.contains(a.type));

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        id: j['id']?.toString() ?? '',
        seq: _int(j['seq']),
        channelId: j['channelId']?.toString() ?? '',
        senderId: j['senderId']?.toString() ?? '',
        text: j['text']?.toString() ?? '',
        attachments: (j['attachments'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((a) => ChatAttachment(Map<String, dynamic>.from(a)))
            .toList(),
        quotedMessage: j['quotedMessage'] is Map ? QuotedMessage.fromJson(Map<String, dynamic>.from(j['quotedMessage'] as Map)) : null,
        clientId: j['clientId']?.toString(),
        createdAt: _date(j['createdAt']) ?? DateTime.now(),
        editedAt: _date(j['editedAt']),
        deletedAt: _date(j['deletedAt']),
      );

  ChatMessage copyWith({SendState? state, QuotedMessage? quotedMessage}) => ChatMessage(
        id: id,
        seq: seq,
        channelId: channelId,
        senderId: senderId,
        text: text,
        attachments: attachments,
        createdAt: createdAt,
        quotedMessage: quotedMessage ?? this.quotedMessage,
        clientId: clientId,
        editedAt: editedAt,
        deletedAt: deletedAt,
        state: state ?? this.state,
      );
}

class ChatPerson {
  final String id;
  final String name;
  final String? avatar;
  final String role;
  final bool isActive;
  final bool isOnline;
  final DateTime? lastSeenAt;

  const ChatPerson({
    required this.id,
    required this.name,
    this.avatar,
    required this.role,
    this.isActive = true,
    this.isOnline = false,
    this.lastSeenAt,
  });

  bool get isStore => role == 'MERCHANT';

  factory ChatPerson.fromJson(Map<String, dynamic> j) => ChatPerson(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Toko',
        avatar: j['avatar'] == null ? null : ApiConfig.assetUrlOrNull(j['avatar'].toString()),
        role: j['role']?.toString() ?? 'MERCHANT',
        isActive: j['isActive'] != false,
        isOnline: j['isOnline'] == true,
        lastSeenAt: _date(j['lastSeenAt']),
      );

  ChatPerson withPresence(bool online, DateTime? seen) =>
      ChatPerson(id: id, name: name, avatar: avatar, role: role, isActive: isActive, isOnline: online, lastSeenAt: seen ?? lastSeenAt);
}

class LastMessagePreview {
  final String id;
  final String senderId;
  final String text;
  final String? attachmentLabel;
  final bool deleted;

  const LastMessagePreview({required this.id, required this.senderId, required this.text, this.attachmentLabel, this.deleted = false});

  factory LastMessagePreview.fromJson(Map<String, dynamic> j) => LastMessagePreview(
        id: j['id']?.toString() ?? '',
        senderId: j['senderId']?.toString() ?? '',
        text: j['text']?.toString() ?? '',
        attachmentLabel: j['attachmentLabel']?.toString(),
        deleted: j['deleted'] == true,
      );

  factory LastMessagePreview.of(ChatMessage m) => LastMessagePreview(
        id: m.id,
        senderId: m.senderId,
        text: m.text,
        attachmentLabel: m.attachments.isEmpty ? null : attachmentLabelOf(m.attachments.first.type),
        deleted: m.isDeleted,
      );

  static String attachmentLabelOf(String type) => switch (type) {
        'IMAGE' => '📷 Foto',
        'VIDEO' => '🎬 Video',
        'PRODUCT_LINK' => '🔗 Link produk',
        'ORDER_LINK' => '🔗 Link pesanan',
        'ORDER_QUOTE' || 'CUSTOM_QUOTE' => '🧾 Penawaran harga',
        'PRINT_FILE' => '📎 File siap print',
        _ => '📎 File',
      };

  /// "Kamu: …", the first line without *bold* marks, or the attachment label.
  String label(String? myId) {
    if (deleted) return 'Pesan dihapus';
    final first = text.split('\n').first.replaceAll(RegExp(r'[*_]'), '').trim();
    final body = first.isNotEmpty ? first : (attachmentLabel ?? 'Lampiran');
    return sameUserId(senderId, myId) ? 'Kamu: $body' : body;
  }
}

class ChatChannel {
  final String id;
  final String customerId;
  final String merchantId;
  final ChatPerson counterpart;
  final LastMessagePreview? lastMessage;
  final DateTime? lastMessageAt;
  final int unreadCount;
  final int otherLastReadSeq;

  const ChatChannel({
    required this.id,
    required this.customerId,
    required this.merchantId,
    required this.counterpart,
    this.lastMessage,
    this.lastMessageAt,
    this.unreadCount = 0,
    this.otherLastReadSeq = 0,
  });

  factory ChatChannel.fromJson(Map<String, dynamic> j) => ChatChannel(
        id: j['id']?.toString() ?? '',
        customerId: j['customerId']?.toString() ?? '',
        merchantId: j['merchantId']?.toString() ?? '',
        counterpart: ChatPerson.fromJson(Map<String, dynamic>.from(j['counterpart'] as Map? ?? const {})),
        lastMessage: j['lastMessage'] is Map ? LastMessagePreview.fromJson(Map<String, dynamic>.from(j['lastMessage'] as Map)) : null,
        lastMessageAt: _date(j['lastMessageAt']),
        unreadCount: _int(j['unreadCount']),
        otherLastReadSeq: _int(j['otherLastReadSeq']),
      );

  ChatChannel copyWith({
    ChatPerson? counterpart,
    LastMessagePreview? lastMessage,
    DateTime? lastMessageAt,
    int? unreadCount,
    int? otherLastReadSeq,
  }) =>
      ChatChannel(
        id: id,
        customerId: customerId,
        merchantId: merchantId,
        counterpart: counterpart ?? this.counterpart,
        lastMessage: lastMessage ?? this.lastMessage,
        lastMessageAt: lastMessageAt ?? this.lastMessageAt,
        unreadCount: unreadCount ?? this.unreadCount,
        otherLastReadSeq: otherLastReadSeq ?? this.otherLastReadSeq,
      );
}

/// A page of history (oldest first).
class MessagePage {
  final List<ChatMessage> messages;
  final bool hasMore;

  const MessagePage(this.messages, this.hasMore);
}

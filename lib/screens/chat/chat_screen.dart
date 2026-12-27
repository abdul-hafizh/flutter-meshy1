import 'dart:async';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/chat.dart';
import '../../providers/auth_controller.dart';
import '../../providers/chat_controller.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/chat_service.dart';
import '../../services/print_file_service.dart';
import '../../services/push_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/chat/chat_message_widgets.dart';
import '../../widgets/chat/print_file_sheet.dart';
import '../../widgets/store_presence.dart';

/// A customer's conversation with one store — Petope's own chat
/// (api-meshy /api/chat + ChatController's socket).
class ChatScreen extends StatefulWidget {
  final String channelId;

  /// Shown straight away while the latest data loads (from the chat list).
  final ChatChannel? initial;

  const ChatScreen({super.key, required this.channelId, this.initial});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _PendingUpload {
  final String key;
  final String name;
  final int size;
  final bool isImage;
  ChatAttachment? attachment;

  _PendingUpload({required this.key, required this.name, required this.size, required this.isImage});
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _random = Random();
  late ChatController _chat;
  StreamSubscription<ChatEvent>? _sub;
  Timer? _typingOff;
  Timer? _typingStop;
  Timer? _clock;
  DateTime _typingSentAt = DateTime.fromMillisecondsSinceEpoch(0);

  ChatChannel? _channel;
  List<ChatMessage> _messages = []; // oldest → newest
  bool _loading = true;
  bool _loadingOlder = false;
  bool _hasMore = false;
  String? _error;
  bool _otherTyping = false;
  ChatMessage? _replyTo;
  ChatMessage? _editing;
  final List<_PendingUpload> _uploads = [];
  bool _sending = false;

  String? get _token => context.read<AuthController>().token;
  String? get _myId => context.read<AuthController>().user?.id;

  @override
  void initState() {
    super.initState();
    PushService.openChatId = widget.channelId;
    _channel = widget.initial;
    _chat = context.read<ChatController>();
    _sub = _chat.events.listen(_onEvent);
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    _text.addListener(() => setState(() {}));
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => mounted ? setState(() {}) : null);
    _load();
  }

  @override
  void dispose() {
    if (PushService.openChatId == widget.channelId) PushService.openChatId = null;
    _stopTyping();
    _sub?.cancel();
    _typingOff?.cancel();
    _clock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _markRead();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------- loading

  Future<void> _load() async {
    final token = _token;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        ChatService.getChannel(token: token, channelId: widget.channelId),
        ChatService.listMessages(token: token, channelId: widget.channelId),
      ]);
      if (!mounted) return;
      final page = results[1] as MessagePage;
      setState(() {
        _channel = results[0] as ChatChannel;
        _messages = page.messages;
        _hasMore = page.hasMore;
      });
      _markRead();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Gagal memuat chat.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onScroll() {
    // The list is reversed: older messages are at the far end.
    if (_scroll.hasClients && _scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _loadOlder();
  }

  Future<void> _loadOlder() async {
    final token = _token;
    final oldest = _messages.where((m) => !m.isPending).firstOrNull;
    if (token == null || oldest == null || _loadingOlder || !_hasMore) return;
    setState(() => _loadingOlder = true);
    try {
      final page = await ChatService.listMessages(token: token, channelId: widget.channelId, before: oldest.seq);
      if (!mounted) return;
      setState(() {
        _messages = _merge(_messages, page.messages);
        _hasMore = page.hasMore;
      });
    } catch (_) {
      // Scrolling up again retries.
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  Future<void> _catchUp() async {
    final token = _token;
    if (token == null) return;
    final last = _messages.lastWhere((m) => !m.isPending, orElse: () => _messages.isEmpty ? _placeholder : _messages.last);
    try {
      final results = await Future.wait([
        ChatService.getChannel(token: token, channelId: widget.channelId),
        last == _placeholder
            ? ChatService.listMessages(token: token, channelId: widget.channelId)
            : ChatService.listMessages(token: token, channelId: widget.channelId, after: last.seq, limit: 100),
      ]);
      if (!mounted) return;
      setState(() {
        _channel = results[0] as ChatChannel;
        _messages = _merge(_messages, (results[1] as MessagePage).messages);
      });
      _markRead();
    } catch (_) {}
  }

  static final _placeholder = ChatMessage(id: '', seq: 0, channelId: '', senderId: '', text: '', attachments: const [], createdAt: DateTime(2000));

  /// Adds/replaces by id; a server copy replaces our optimistic one (same clientId).
  List<ChatMessage> _merge(List<ChatMessage> list, List<ChatMessage> incoming) {
    final byId = <String, ChatMessage>{for (final m in list) m.id: m};
    for (final m in incoming) {
      if (m.clientId != null) byId.removeWhere((_, v) => v.isPending && v.clientId == m.clientId);
      byId[m.id] = m;
    }
    final out = byId.values.toList()
      ..sort((a, b) {
        if (a.isPending != b.isPending) return a.isPending ? 1 : -1;
        return a.isPending ? a.createdAt.compareTo(b.createdAt) : a.seq.compareTo(b.seq);
      });
    return out;
  }

  Future<void> _markRead() async {
    final token = _token;
    if (token == null || !mounted) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    try {
      await ChatService.markRead(token: token, channelId: widget.channelId);
    } catch (_) {}
  }

  // ----------------------------------------------------------------- events

  void _onEvent(ChatEvent e) {
    if (!mounted) return;
    if (e.type == 'reconnected') {
      _catchUp();
      return;
    }
    if (e.type == 'presence') {
      final ch = _channel;
      if (ch != null && sameUserId(e.data['userId']?.toString(), ch.counterpart.id)) {
        setState(() => _channel = ch.copyWith(
              counterpart: ch.counterpart.withPresence(e.data['isOnline'] == true, DateTime.tryParse('${e.data['lastSeenAt']}')?.toLocal()),
            ));
      }
      return;
    }
    if (e.channelId != widget.channelId) return;
    switch (e.type) {
      case 'message.new':
        final m = ChatMessage.fromJson(Map<String, dynamic>.from(e.data['message'] as Map));
        setState(() {
          _messages = _merge(_messages, [m]);
          if (!sameUserId(m.senderId, _myId)) _otherTyping = false;
        });
        if (!sameUserId(m.senderId, _myId)) _markRead();
      case 'message.updated':
        final m = ChatMessage.fromJson(Map<String, dynamic>.from(e.data['message'] as Map));
        setState(() {
          _messages = [
            for (final x in _messages)
              if (x.id == m.id)
                m
              else if (m.isDeleted && x.quotedMessage?.id == m.id)
                x.copyWith(quotedMessage: QuotedMessage(id: m.id, senderId: m.senderId, text: '', deleted: true))
              else
                x,
          ];
        });
      case 'read':
        final ch = _channel;
        final seq = e.data['lastReadSeq'];
        if (ch != null && seq is num && !sameUserId(e.data['userId']?.toString(), _myId)) {
          setState(() => _channel = ch.copyWith(otherLastReadSeq: max(ch.otherLastReadSeq, seq.toInt())));
        }
      case 'typing':
        if (sameUserId(e.data['userId']?.toString(), _myId)) return;
        final typing = e.data['typing'] == true;
        setState(() => _otherTyping = typing);
        _typingOff?.cancel();
        if (typing) _typingOff = Timer(const Duration(seconds: 6), () => mounted ? setState(() => _otherTyping = false) : null);
    }
  }

  // ---------------------------------------------------------------- typing

  void _onTextChanged(String _) {
    if (_editing != null) return;
    if (DateTime.now().difference(_typingSentAt) > const Duration(seconds: 3)) {
      _chat.emitTyping(widget.channelId, true);
      _typingSentAt = DateTime.now();
    }
    _typingStop?.cancel();
    _typingStop = Timer(const Duration(seconds: 4), _stopTyping);
  }

  void _stopTyping() {
    _typingStop?.cancel();
    if (_typingSentAt.millisecondsSinceEpoch > 0) _chat.emitTyping(widget.channelId, false);
    _typingSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  }

  // ---------------------------------------------------------------- sending

  String _newClientId() => '${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 32)}';

  Future<void> _send({String? text, List<ChatAttachment>? attachments, ChatMessage? retry}) async {
    final token = _token;
    final myId = _myId;
    if (token == null || myId == null) return;
    final body = retry?.text ?? (text ?? _text.text).trim();
    final files = retry?.attachments ?? attachments ?? _uploads.map((u) => u.attachment).whereType<ChatAttachment>().toList();
    if (body.isEmpty && files.isEmpty) return;
    final quoted = retry?.quotedMessage ?? (_replyTo == null ? null : QuotedMessage.of(_replyTo!));
    final clientId = retry?.clientId ?? _newClientId();
    final optimistic = ChatMessage(
      id: 'local-$clientId',
      seq: 0,
      channelId: widget.channelId,
      senderId: myId,
      text: body,
      attachments: files,
      quotedMessage: quoted,
      clientId: clientId,
      createdAt: retry?.createdAt ?? DateTime.now(),
      state: SendState.sending,
    );
    setState(() {
      _messages = _merge(_messages.where((m) => m.id != optimistic.id).toList(), [optimistic]);
      if (retry == null && text == null) {
        _text.clear();
        _uploads.clear();
      }
      _replyTo = null;
    });
    _stopTyping();
    _jumpToBottom();
    try {
      final sent = await ChatService.sendMessage(
        token: token,
        channelId: widget.channelId,
        text: body,
        attachments: files,
        quotedMessageId: quoted?.id,
        clientId: clientId,
      );
      if (mounted) setState(() => _messages = _merge(_messages, [sent]));
    } on ApiException catch (e) {
      _failed(optimistic, e.message);
    } catch (_) {
      _failed(optimistic, 'Pesan gagal terkirim.');
    }
  }

  void _failed(ChatMessage m, String message) {
    if (!mounted) return;
    setState(() => _messages = [for (final x in _messages) x.id == m.id ? x.copyWith(state: SendState.failed) : x]);
    _toast(message);
  }

  Future<void> _saveEdit() async {
    final token = _token;
    final editing = _editing;
    if (token == null || editing == null) return;
    final text = _text.text.trim();
    if (text.isEmpty && editing.attachments.isEmpty) return _toast('Pesan tidak boleh kosong.');
    setState(() => _sending = true);
    try {
      final updated = await ChatService.editMessage(token: token, messageId: editing.id, text: text);
      if (!mounted) return;
      setState(() {
        _messages = [for (final m in _messages) m.id == updated.id ? updated : m];
        _editing = null;
        _text.clear();
      });
    } on ApiException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(ChatMessage m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus pesan?'),
        content: const Text('Pesan akan dihapus untuk kamu dan toko.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Batal')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Hapus', style: TextStyle(color: Color(0xFFE0453A)))),
        ],
      ),
    );
    final token = _token;
    if (ok != true || token == null) return;
    try {
      final updated = await ChatService.deleteMessage(token: token, messageId: m.id);
      if (mounted) setState(() => _messages = [for (final x in _messages) x.id == updated.id ? updated : x]);
    } on ApiException catch (e) {
      _toast(e.message);
    }
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    });
  }

  // ---------------------------------------------------------------- files

  Future<void> _pickAttachment() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Foto dari galeri'), onTap: () => Navigator.of(ctx).pop('gallery')),
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Ambil foto'), onTap: () => Navigator.of(ctx).pop('camera')),
            ListTile(leading: const Icon(Icons.videocam_outlined), title: const Text('Video'), onTap: () => Navigator.of(ctx).pop('video')),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Dokumen'),
              subtitle: const Text('PDF, Word, Excel, ZIP, dll. Maks. 25 MB'),
              onTap: () => Navigator.of(ctx).pop('document'),
            ),
            ListTile(
              leading: const Icon(Icons.view_in_ar_outlined, color: AppColors.purple),
              title: const Text('File Siap Print (3D)'),
              subtitle: const Text('STL, OBJ, 3MF, STEP — seller bisa langsung menghitung harga'),
              onTap: () => Navigator.of(ctx).pop('print'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    try {
      switch (choice) {
        case 'gallery':
          final picked = await ImagePicker().pickMultiImage(imageQuality: 90, limit: ChatService.maxAttachments);
          for (final f in picked) {
            await _upload(f, isImage: true);
          }
        case 'camera':
          final f = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85);
          if (f != null) await _upload(f, isImage: true);
        case 'video':
          final f = await ImagePicker().pickVideo(source: ImageSource.gallery);
          if (f != null) await _upload(f, isImage: false);
        case 'document':
          final files = await FilePicker.pickFiles(type: FileType.any);
          for (final f in files) {
            final ext = (f.extension ?? '').toLowerCase();
            if (PrintFileService.allowedExtensions.contains(ext)) {
              // A 3D file goes through the print-file form, as before.
              await _sendPrintFile(f.xFile, f.name, await f.length() ?? 0);
              return;
            }
            await _upload(f.xFile, isImage: false, name: f.name);
          }
        case 'print':
          await _sendPrintFile(null, null, null);
      }
    } catch (_) {
      _toast('File tidak bisa dibuka. Coba lagi.');
    }
  }

  Future<void> _sendPrintFile(XFile? file, String? name, int? size) async {
    final merchantId = _channel?.merchantId;
    if (merchantId == null) return;
    if (size != null && size > PrintFileService.maxBytes) return _toast('Ukuran file terlalu besar.');
    // The server posts the PRINT_FILE card into this chat; it arrives live.
    await showPrintFileSheet(context, merchantId: merchantId, fileName: name, file: file, fileSize: size);
  }

  Future<void> _upload(XFile file, {required bool isImage, String? name}) async {
    final token = _token;
    if (token == null) return;
    final fileName = name ?? file.name;
    final size = await file.length();
    if (_uploads.length >= ChatService.maxAttachments) return _toast('Maksimal ${ChatService.maxAttachments} lampiran per pesan.');
    final problem = ChatService.fileProblem(fileName, size);
    if (problem != null) return _toast('$fileName: $problem');
    final pending = _PendingUpload(key: _newClientId(), name: fileName, size: size, isImage: isImage);
    setState(() => _uploads.add(pending));
    try {
      final a = await ChatService.uploadFile(token: token, channelId: widget.channelId, fileName: fileName, size: size, stream: file.openRead());
      if (mounted) setState(() => pending.attachment = a);
    } on ApiException catch (e) {
      if (mounted) setState(() => _uploads.remove(pending));
      _toast('$fileName: ${e.message}');
    } catch (_) {
      if (mounted) setState(() => _uploads.remove(pending));
      _toast('$fileName: upload gagal.');
    }
  }

  // ---------------------------------------------------------------- actions

  Future<void> _showActions(ChatMessage m) async {
    if (m.isDeleted || m.isPending) return;
    final mine = sameUserId(m.senderId, _myId);
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.reply_rounded), title: const Text('Balas'), onTap: () => Navigator.of(ctx).pop('reply')),
            if (m.text.isNotEmpty)
              ListTile(leading: const Icon(Icons.copy_rounded), title: const Text('Salin teks'), onTap: () => Navigator.of(ctx).pop('copy')),
            if (mine && !m.hasServerCard) ...[
              ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('Edit'), onTap: () => Navigator.of(ctx).pop('edit')),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFE0453A)),
                title: const Text('Hapus', style: TextStyle(color: Color(0xFFE0453A))),
                onTap: () => Navigator.of(ctx).pop('delete'),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'reply':
        setState(() {
          _editing = null;
          _replyTo = m;
        });
        _focus.requestFocus();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.text));
        _toast('Teks disalin.');
      case 'edit':
        setState(() {
          _replyTo = null;
          _editing = m;
          _text.text = m.text;
          _uploads.clear();
        });
        _focus.requestFocus();
      case 'delete':
        await _delete(m);
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final ch = _channel;
    final other = ch?.counterpart;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        elevation: 0,
        titleSpacing: 0,
        title: other == null
            ? const Text('Chat')
            : Row(
                children: [
                  StoreAvatar(merchantId: ch!.merchantId, avatar: other.avatar, radius: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(other.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        Text(
                          _otherTyping ? 'sedang mengetik...' : storePresenceLabel(other.isOnline, other.lastSeenAt),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: _otherTyping ? FontWeight.w700 : FontWeight.w500,
                            color: _otherTyping ? AppColors.purple : (other.isOnline ? AppColors.success : AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
        actions: [
          IconButton(
            tooltip: 'Kirim File Siap Print',
            icon: const Icon(Icons.upload_file_rounded),
            onPressed: ch == null ? null : () => _sendPrintFile(null, null, null),
          ),
        ],
      ),
      body: Column(
        children: [
          if (other != null && !other.isActive)
            Container(
              width: double.infinity,
              color: AppColors.surfaceMuted,
              padding: const EdgeInsets.all(10),
              child: const Text('Toko ini sedang tidak aktif, pesan tidak bisa dikirim.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            ),
          Expanded(child: _body()),
          if (other == null || other.isActive) _composer(),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading && _messages.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null && _messages.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('Coba lagi')),
          ],
        ),
      );
    }
    if (_messages.isEmpty) {
      return const Center(child: Text('Belum ada pesan. Sapa tokonya!', style: TextStyle(color: AppColors.textSecondary)));
    }
    final count = _messages.length + (_otherTyping ? 1 : 0) + 1;
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      itemCount: count,
      itemBuilder: (context, i) {
        if (_otherTyping && i == 0) return const _TypingBubble();
        final idx = i - (_otherTyping ? 1 : 0);
        if (idx == _messages.length) {
          if (_hasMore) {
            return const Padding(padding: EdgeInsets.all(12), child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))));
          }
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: Text('Awal percakapan', style: TextStyle(fontSize: 11, color: AppColors.textFaint))),
          );
        }
        final m = _messages[_messages.length - 1 - idx];
        final older = _messages.length - 2 - idx >= 0 ? _messages[_messages.length - 2 - idx] : null;
        final newDay = older == null || !_sameDay(older.createdAt, m.createdAt);
        final mine = sameUserId(m.senderId, _myId);
        return Column(
          children: [
            if (newDay) _DayChip(date: m.createdAt),
            _Bubble(
              message: m,
              mine: mine,
              read: !m.isPending && m.seq <= (_channel?.otherLastReadSeq ?? 0),
              quotedName: m.quotedMessage == null ? '' : (sameUserId(m.quotedMessage!.senderId, _myId) ? 'Kamu' : (_channel?.counterpart.name ?? 'Toko')),
              onLongPress: () => _showActions(m),
              onRetry: () => _send(retry: m),
              onDiscard: () => setState(() => _messages.removeWhere((x) => x.id == m.id)),
            ),
          ],
        );
      },
    );
  }

  static bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  Widget _composer() {
    final uploading = _uploads.any((u) => u.attachment == null);
    final hasContent = _text.text.trim().isNotEmpty || (_editing == null && _uploads.isNotEmpty);
    final canSend = !_sending && !uploading && hasContent && _channel != null;
    final banner = _editing ?? _replyTo;
    return Container(
      color: AppColors.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (banner != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                  decoration: BoxDecoration(color: AppColors.surfaceMuted, borderRadius: BorderRadius.circular(12)),
                  child: Row(
                    children: [
                      Icon(_editing != null ? Icons.edit_outlined : Icons.reply_rounded, size: 16, color: AppColors.purple),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _editing != null ? 'Edit pesan' : 'Balas ${sameUserId(banner.senderId, _myId) ? 'pesanmu' : (_channel?.counterpart.name ?? 'toko')}',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.purple),
                            ),
                            Text(
                              banner.text.isNotEmpty ? banner.text : (banner.attachments.isEmpty ? 'Lampiran' : LastMessagePreview.attachmentLabelOf(banner.attachments.first.type)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() {
                          if (_editing != null) _text.clear();
                          _editing = null;
                          _replyTo = null;
                        }),
                      ),
                    ],
                  ),
                ),
              if (_uploads.isNotEmpty)
                SizedBox(
                  height: 56,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [for (final u in _uploads) _UploadChip(upload: u, onRemove: () => setState(() => _uploads.remove(u)))],
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (_editing == null)
                    IconButton(
                      tooltip: 'Lampiran',
                      onPressed: _channel == null ? null : _pickAttachment,
                      icon: const Icon(Icons.attach_file_rounded, color: AppColors.textSecondary),
                    ),
                  Expanded(
                    child: TextField(
                      controller: _text,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: ChatService.maxText,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: _onTextChanged,
                      decoration: InputDecoration(
                        hintText: _editing != null ? 'Ubah pesan...' : 'Tulis pesan...',
                        counterText: '',
                        isDense: true,
                        filled: true,
                        fillColor: AppColors.surfaceMuted,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(gradient: canSend ? AppColors.brandGradient : null, color: canSend ? null : AppColors.border, shape: BoxShape.circle),
                    child: IconButton(
                      tooltip: uploading ? 'Tunggu upload selesai' : 'Kirim',
                      onPressed: canSend ? (_editing != null ? _saveEdit : () => _send()) : null,
                      icon: _sending
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : Icon(_editing != null ? Icons.check_rounded : Icons.send_rounded, size: 18, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UploadChip extends StatelessWidget {
  final _PendingUpload upload;
  final VoidCallback onRemove;

  const _UploadChip({required this.upload, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final a = upload.attachment;
    return Container(
      width: 150,
      margin: const EdgeInsets.only(right: 6, bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          SizedBox(
            width: 36,
            height: 36,
            child: a == null
                ? const Padding(padding: EdgeInsets.all(9), child: CircularProgressIndicator(strokeWidth: 2))
                : (a.type == 'IMAGE' && a.thumbUrl != null)
                    ? ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.network(a.thumbUrl!, fit: BoxFit.cover))
                    : Icon(a.type == 'VIDEO' ? Icons.videocam_outlined : Icons.description_outlined, color: AppColors.purple),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(upload.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                Text(a == null ? 'Mengunggah...' : chatFileSize(upload.size), style: const TextStyle(fontSize: 10.5, color: AppColors.textSecondary)),
              ],
            ),
          ),
          GestureDetector(onTap: onRemove, child: const Icon(Icons.close_rounded, size: 16, color: AppColors.textFaint)),
        ],
      ),
    );
  }
}

class _DayChip extends StatelessWidget {
  final DateTime date;

  const _DayChip({required this.date});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;
    const months = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
    final label = diff == 0 ? 'Hari ini' : (diff == 1 ? 'Kemarin' : '${date.day} ${months[date.month - 1]} ${date.year}');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20)),
          child: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
        ),
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  const _TypingBubble();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16)),
        child: const Text('mengetik...', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage message;
  final bool mine;
  final bool read;
  final String quotedName;
  final VoidCallback onLongPress;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;

  const _Bubble({
    required this.message,
    required this.mine,
    required this.read,
    required this.quotedName,
    required this.onLongPress,
    required this.onRetry,
    required this.onDiscard,
  });

  @override
  Widget build(BuildContext context) {
    final m = message;
    final textColor = mine ? Colors.white : AppColors.textPrimary;
    final time = '${m.createdAt.hour.toString().padLeft(2, '0')}:${m.createdAt.minute.toString().padLeft(2, '0')}';
    final maxWidth = MediaQuery.of(context).size.width * 0.78;

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                if (m.isDeleted)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(16)),
                    child: const Text('Pesan ini telah dihapus', style: TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, color: AppColors.textFaint)),
                  )
                else ...[
                  if (m.text.isNotEmpty || m.quotedMessage != null)
                    Opacity(
                      opacity: m.state == SendState.failed ? 0.6 : 1,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: mine ? AppColors.purple : AppColors.surface,
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(16),
                            topRight: const Radius.circular(16),
                            bottomLeft: Radius.circular(mine ? 16 : 4),
                            bottomRight: Radius.circular(mine ? 4 : 16),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (m.quotedMessage != null) _Quote(quote: m.quotedMessage!, name: quotedName, mine: mine),
                            if (m.text.isNotEmpty) Text.rich(chatRichText(m.text, TextStyle(fontSize: 14, color: textColor, height: 1.3))),
                          ],
                        ),
                      ),
                    ),
                  if (m.attachments.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: m.text.isNotEmpty ? 4 : 0),
                      child: MessageAttachments(attachments: m.attachments, mine: mine),
                    ),
                ],
                Padding(
                  padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (m.editedAt != null && !m.isDeleted) const Text('diedit · ', style: TextStyle(fontSize: 10, color: AppColors.textFaint)),
                      Text(time, style: const TextStyle(fontSize: 10, color: AppColors.textFaint)),
                      if (mine && !m.isDeleted) ...[
                        const SizedBox(width: 3),
                        if (m.state == SendState.sending)
                          const Icon(Icons.schedule_rounded, size: 12, color: AppColors.textFaint)
                        else if (m.state == SendState.failed) ...[
                          const Icon(Icons.error_outline_rounded, size: 12, color: Color(0xFFE0453A)),
                          GestureDetector(
                            onTap: onRetry,
                            child: const Text(' Gagal · Kirim ulang', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFE0453A))),
                          ),
                          GestureDetector(onTap: onDiscard, child: const Text(' · Buang', style: TextStyle(fontSize: 10.5, color: Color(0xFFE0453A)))),
                        ] else
                          Icon(read ? Icons.done_all_rounded : Icons.done_rounded, size: 14, color: read ? const Color(0xFF3B82F6) : AppColors.textFaint),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Quote extends StatelessWidget {
  final QuotedMessage quote;
  final String name;
  final bool mine;

  const _Quote({required this.quote, required this.name, required this.mine});

  @override
  Widget build(BuildContext context) {
    final color = mine ? Colors.white : AppColors.textPrimary;
    final body = quote.deleted
        ? 'Pesan dihapus'
        : (quote.text.isNotEmpty ? quote.text : (quote.attachmentName ?? (quote.attachmentType == null ? 'Lampiran' : LastMessagePreview.attachmentLabelOf(quote.attachmentType!))));
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      decoration: BoxDecoration(
        color: mine ? Colors.white.withValues(alpha: 0.15) : AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: mine ? Colors.white70 : AppColors.purple, width: 3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (quote.thumbUrl != null && !quote.deleted) ...[
            ClipRRect(borderRadius: BorderRadius.circular(4), child: Image.network(quote.thumbUrl!, width: 32, height: 32, fit: BoxFit.cover)),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(name, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
                Text(body, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: color.withValues(alpha: 0.85))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

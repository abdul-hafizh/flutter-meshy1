import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/chat.dart';
import '../../models/merchant.dart';
import '../../providers/auth_controller.dart';
import '../../providers/chat_controller.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/chat_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/store_presence.dart';
import 'chat_screen.dart';

/// Customer's chat inbox, reachable from the chat icon on the home screen
/// header. Lists every conversation the customer already has with a store
/// (newest first, live), and starts a new one via [_NewChatSheet].
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  static const _page = 30;
  List<ChatChannel> _channels = [];
  bool _loading = true;
  bool _hasMore = false;
  bool _loadingMore = false;
  String? _error;
  bool _openingNewChat = false;
  StreamSubscription<ChatEvent>? _sub;
  final _scroll = ScrollController();

  String? get _token => context.read<AuthController>().token;
  String? get _myId => context.read<AuthController>().user?.id;

  @override
  void initState() {
    super.initState();
    _sub = context.read<ChatController>().events.listen(_onEvent);
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 200) _loadMore();
    });
    _load();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = _token;
    if (token == null) {
      setState(() {
        _loading = false;
        _error = 'Sesi kamu berakhir. Silakan login ulang.';
      });
      return;
    }
    try {
      final res = await ChatService.listChannels(token: token, limit: _page);
      if (!mounted) return;
      setState(() {
        _channels = res.channels;
        _hasMore = res.hasMore;
        _error = null;
      });
    } on ApiException catch (e) {
      if (mounted && _channels.isEmpty) setState(() => _error = e.message);
    } catch (_) {
      if (mounted && _channels.isEmpty) setState(() => _error = 'Gagal membuka chat. Coba lagi.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    final token = _token;
    if (token == null || !_hasMore || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final res = await ChatService.listChannels(token: token, offset: _channels.length, limit: _page);
      if (!mounted) return;
      setState(() {
        _channels = [..._channels, ...res.channels.where((c) => !_channels.any((x) => x.id == c.id))];
        _hasMore = res.hasMore;
      });
    } catch (_) {
      // Scrolling again retries.
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _patch(String id, ChatChannel Function(ChatChannel c) fn) {
    setState(() => _channels = [for (final c in _channels) c.id == id ? fn(c) : c]);
  }

  void _onEvent(ChatEvent e) {
    if (!mounted) return;
    switch (e.type) {
      case 'reconnected':
        _load();
      case 'message.new':
        final id = e.channelId;
        final index = _channels.indexWhere((c) => c.id == id);
        if (index < 0) {
          _load();
          return;
        }
        final m = ChatMessage.fromJson(Map<String, dynamic>.from(e.data['message'] as Map));
        final updated = _channels[index].copyWith(
          lastMessage: LastMessagePreview.of(m),
          lastMessageAt: m.createdAt,
          unreadCount: (e.data['unreadCount'] as num?)?.toInt(),
        );
        setState(() => _channels = [updated, ..._channels.where((c) => c.id != id)]);
      case 'message.updated':
        final m = ChatMessage.fromJson(Map<String, dynamic>.from(e.data['message'] as Map));
        _patch(e.channelId ?? '', (c) => c.lastMessage?.id == m.id ? c.copyWith(lastMessage: LastMessagePreview.of(m)) : c);
      case 'read':
        final unread = e.data['unreadCount'];
        if (unread is num) _patch(e.channelId ?? '', (c) => c.copyWith(unreadCount: unread.toInt()));
      case 'presence':
        final userId = e.data['userId']?.toString();
        final online = e.data['isOnline'] == true;
        final seen = DateTime.tryParse('${e.data['lastSeenAt']}')?.toLocal();
        setState(() => _channels = [
              for (final c in _channels)
                sameUserId(c.counterpart.id, userId) ? c.copyWith(counterpart: c.counterpart.withPresence(online, seen)) : c,
            ]);
    }
  }

  Future<void> _open(ChatChannel c) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(channelId: c.id, initial: c)));
    if (mounted) _load();
  }

  Future<void> _startNewChat() async {
    final token = _token;
    if (token == null) return;

    final merchant = await showModalBottomSheet<Merchant>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _NewChatSheet(),
    );
    if (merchant == null || !mounted) return;

    setState(() => _openingNewChat = true);
    try {
      final info = await ChatService.createOrGetChannel(token: token, merchantId: merchant.id);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ChatScreen(channelId: info.channelId, initial: info.channel)),
      );
      if (mounted) _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal membuka chat. Coba lagi.')),
      );
    } finally {
      if (mounted) setState(() => _openingNewChat = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Chat'),
        backgroundColor: AppColors.surface,
        elevation: 0,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openingNewChat ? null : _startNewChat,
        icon: _openingNewChat
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : const Icon(Icons.add_comment_rounded),
        label: const Text('Chat Baru'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _ErrorState(message: _error!, onRetry: () {
                  setState(() => _loading = true);
                  _load();
                })
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _channels.isEmpty
                      ? ListView(children: const [SizedBox(height: 120), _EmptyChatState()])
                      : ListView.separated(
                          controller: _scroll,
                          padding: const EdgeInsets.only(bottom: 96),
                          itemCount: _channels.length + (_hasMore ? 1 : 0),
                          separatorBuilder: (_, _) => const Divider(height: 1, indent: 76, color: AppColors.border),
                          itemBuilder: (context, i) {
                            if (i == _channels.length) {
                              return const Padding(padding: EdgeInsets.all(16), child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))));
                            }
                            return _ChannelTile(channel: _channels[i], myId: _myId, onTap: () => _open(_channels[i]));
                          },
                        ),
                ),
    );
  }
}

class _ChannelTile extends StatelessWidget {
  final ChatChannel channel;
  final String? myId;
  final VoidCallback onTap;

  const _ChannelTile({required this.channel, required this.myId, required this.onTap});

  String _time(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(DateTime(t.year, t.month, t.day)).inDays;
    String two(int n) => n.toString().padLeft(2, '0');
    if (diff == 0) return '${two(t.hour)}:${two(t.minute)}';
    if (diff == 1) return 'Kemarin';
    return '${two(t.day)}/${two(t.month)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = channel;
    final unread = c.unreadCount > 0;
    return InkWell(
      onTap: onTap,
      child: Container(
        color: AppColors.surface,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Stack(
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: AppColors.surfaceMuted,
                  backgroundImage: c.counterpart.avatar != null ? NetworkImage(c.counterpart.avatar!) : null,
                  child: c.counterpart.avatar == null ? const Icon(Icons.storefront_rounded, color: AppColors.purple) : null,
                ),
                if (c.counterpart.isOnline)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(color: AppColors.success, shape: BoxShape.circle, border: Border.all(color: AppColors.surface, width: 2)),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.counterpart.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14.5, fontWeight: unread ? FontWeight.w800 : FontWeight.w700, color: AppColors.textPrimary),
                        ),
                      ),
                      Text(
                        _time(c.lastMessageAt),
                        style: TextStyle(fontSize: 11, fontWeight: unread ? FontWeight.w700 : FontWeight.w400, color: unread ? AppColors.purple : AppColors.textFaint),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.lastMessage?.label(myId) ?? storePresenceLabel(c.counterpart.isOnline, c.counterpart.lastSeenAt),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontStyle: c.lastMessage?.deleted == true ? FontStyle.italic : FontStyle.normal,
                            fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                            color: unread ? AppColors.textPrimary : AppColors.textSecondary,
                          ),
                        ),
                      ),
                      if (unread)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: AppColors.purple, borderRadius: BorderRadius.circular(10)),
                          child: Text(c.unreadCount > 99 ? '99+' : '${c.unreadCount}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyChatState extends StatelessWidget {
  const _EmptyChatState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.chat_bubble_outline_rounded, size: 40, color: AppColors.textFaint),
            const SizedBox(height: 12),
            const Text(
              'Belum ada percakapan',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 4),
            const Text(
              'Mulai chat dengan penjual lewat tombol di bawah.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 40, color: AppColors.textFaint),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Coba lagi')),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet listing merchants a customer can start a fresh conversation
/// with — reused from the same `/chat/merchants` list `JobDetailView` uses,
/// but without any order attached (`jobId` stays null).
class _NewChatSheet extends StatefulWidget {
  const _NewChatSheet();

  @override
  State<_NewChatSheet> createState() => _NewChatSheetState();
}

class _NewChatSheetState extends State<_NewChatSheet> {
  bool _loading = true;
  List<Merchant> _merchants = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    try {
      final merchants = await ChatService.listMerchants(token: token);
      if (!mounted) return;
      setState(() => _merchants = merchants);
    } catch (_) {
      // Best-effort — the sheet just shows an empty state below.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.75),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Row(
                children: [
                  Text(
                    'Pilih Penjual',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                  ),
                ],
              ),
            ),
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : _merchants.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Center(
                            child: Text(
                              'Belum ada penjual yang tersedia.',
                              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                          itemCount: _merchants.length,
                          separatorBuilder: (context, i) => const SizedBox(height: 10),
                          itemBuilder: (context, i) {
                            final merchant = _merchants[i];
                            return _MerchantOption(
                              merchant: merchant,
                              onTap: () => Navigator.of(context).pop(merchant),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MerchantOption extends StatelessWidget {
  final Merchant merchant;
  final VoidCallback onTap;

  const _MerchantOption({required this.merchant, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.surfaceMuted,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              StoreAvatar(merchantId: merchant.id, avatar: merchant.avatar, radius: 20, backgroundColor: AppColors.surface),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      merchant.fullName.isNotEmpty ? merchant.fullName : 'Penjual',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                    ),
                    if (merchant.address != null && merchant.address!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          merchant.address!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/chat.dart';
import '../../screens/orders/order_detail_screen.dart';
import '../../theme/app_theme.dart';
import '../product_video.dart';
import 'link_attachment_builders.dart';
import 'print_file_sheet.dart';
import 'quote_card.dart';

String chatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1).replaceAll('.', ',')} MB';
}

/// WhatsApp-style *bold* and _italic_ (the server's price cards use them).
TextSpan chatRichText(String text, TextStyle style) {
  final spans = <TextSpan>[];
  final re = RegExp(r'\*([^*\n]+)\*|_([^_\n]+)_');
  var last = 0;
  for (final m in re.allMatches(text)) {
    if (m.start > last) spans.add(TextSpan(text: text.substring(last, m.start)));
    spans.add(m.group(1) != null
        ? TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w800))
        : TextSpan(text: m.group(2), style: const TextStyle(fontStyle: FontStyle.italic)));
    last = m.end;
  }
  if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
  return TextSpan(style: style, children: spans);
}

Future<void> openChatFile(BuildContext context, ChatAttachment a) async {
  final url = a.url;
  if (url == null) return;
  final ok = await launchUrl(Uri.parse('$url&download=1'), mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('File tidak bisa dibuka.')));
  }
}

/// Everything a message can carry: photos, videos and documents, and the
/// cards (PRODUCT_LINK, ORDER_LINK, ORDER_QUOTE, CUSTOM_QUOTE, PRINT_FILE).
class MessageAttachments extends StatelessWidget {
  final List<ChatAttachment> attachments;
  final bool mine;

  const MessageAttachments({super.key, required this.attachments, required this.mine});

  @override
  Widget build(BuildContext context) {
    final images = attachments.where((a) => a.type == 'IMAGE').toList();
    final others = attachments.where((a) => a.type != 'IMAGE').toList();
    return Column(
      crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (images.isNotEmpty) _ImageGrid(images: images),
        for (final a in others)
          Padding(padding: const EdgeInsets.only(top: 4), child: _card(context, a)),
      ],
    );
  }

  Widget _card(BuildContext context, ChatAttachment a) {
    switch (a.type) {
      case 'VIDEO':
        return _VideoTile(attachment: a);
      case 'FILE':
        return _FileTile(attachment: a);
      case 'PRODUCT_LINK':
        return ProductLinkCard(data: a.data);
      case 'ORDER_LINK':
        return OrderLinkCard(data: a.data);
      case 'CUSTOM_QUOTE':
        return QuoteCard(data: a.data);
      case 'PRINT_FILE':
        return PrintFileCard(data: a.data);
      case 'ORDER_QUOTE':
        return _OrderQuoteTile(data: a.data);
      default:
        return const SizedBox.shrink();
    }
  }
}

class _ImageGrid extends StatelessWidget {
  final List<ChatAttachment> images;

  const _ImageGrid({required this.images});

  @override
  Widget build(BuildContext context) {
    if (images.length == 1) {
      final a = images.first;
      final ratio = (a.width != null && a.height != null && a.height! > 0) ? (a.width! / a.height!).clamp(0.6, 1.6) : 4 / 3;
      return _ImageTile(attachment: a, all: images, width: 220, height: 220 / ratio);
    }
    return SizedBox(
      width: 222,
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        children: [for (final a in images) _ImageTile(attachment: a, all: images, width: 110, height: 110)],
      ),
    );
  }
}

class _ImageTile extends StatelessWidget {
  final ChatAttachment attachment;
  final List<ChatAttachment> all;
  final double width;
  final double height;

  const _ImageTile({required this.attachment, required this.all, required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    final src = attachment.thumbUrl;
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatImageViewer(images: all, initial: all.indexOf(attachment)),
      )),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: width,
          height: height,
          color: AppColors.surfaceMuted,
          child: src == null
              ? const Icon(Icons.broken_image_outlined, color: AppColors.textFaint)
              : Image.network(
                  src,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: AppColors.textFaint),
                ),
        ),
      ),
    );
  }
}

/// Full-screen photos: swipe between them, pinch to zoom, download.
class ChatImageViewer extends StatefulWidget {
  final List<ChatAttachment> images;
  final int initial;

  const ChatImageViewer({super.key, required this.images, this.initial = 0});

  @override
  State<ChatImageViewer> createState() => _ChatImageViewerState();
}

class _ChatImageViewerState extends State<ChatImageViewer> {
  late final _controller = PageController(initialPage: widget.initial);
  late int _index = widget.initial;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.images[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.images.length > 1 ? '${_index + 1} / ${widget.images.length}' : current.fileName, style: const TextStyle(fontSize: 15)),
        actions: [
          IconButton(
            tooltip: 'Unduh',
            icon: const Icon(Icons.download_rounded),
            onPressed: () => openChatFile(context, current),
          ),
        ],
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: widget.images.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (_, i) => InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: Image.network(
              widget.images[i].url ?? '',
              fit: BoxFit.contain,
              loadingBuilder: (_, child, progress) =>
                  progress == null ? child : const Center(child: CircularProgressIndicator(color: Colors.white)),
              errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
            ),
          ),
        ),
      ),
    );
  }
}

class _VideoTile extends StatelessWidget {
  final ChatAttachment attachment;

  const _VideoTile({required this.attachment});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _ChatVideoPage(attachment: attachment))),
      child: Container(
        width: 220,
        height: 140,
        decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(12)),
        child: Stack(
          children: [
            const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 48)),
            Positioned(
              left: 10,
              right: 10,
              bottom: 8,
              child: Text(
                '${attachment.fileName} · ${chatFileSize(attachment.size)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatVideoPage extends StatelessWidget {
  final ChatAttachment attachment;

  const _ChatVideoPage({required this.attachment});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(attachment.fileName, style: const TextStyle(fontSize: 15)),
        actions: [
          IconButton(tooltip: 'Unduh', icon: const Icon(Icons.download_rounded), onPressed: () => openChatFile(context, attachment)),
        ],
      ),
      body: Center(
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: ProductVideo(path: attachment.url ?? '', poster: Container(color: Colors.black)),
        ),
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  final ChatAttachment attachment;

  const _FileTile({required this.attachment});

  @override
  Widget build(BuildContext context) {
    final name = attachment.fileName;
    final dot = name.lastIndexOf('.');
    final ext = dot >= 0 ? name.substring(dot + 1).toUpperCase() : 'FILE';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => openChatFile(context, attachment),
        child: Container(
          width: 240,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: AppColors.purple.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.description_outlined, size: 18, color: AppColors.purple),
                    Text(ext.length > 4 ? ext.substring(0, 4) : ext, style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: AppColors.purple)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                    Text(chatFileSize(attachment.size), style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              const Icon(Icons.download_rounded, size: 18, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }
}

/// ORDER_QUOTE (a store's price for a ready-to-print order): the details are
/// in the message text; this opens the order to pay.
class _OrderQuoteTile extends StatelessWidget {
  final Map<String, dynamic> data;

  const _OrderQuoteTile({required this.data});

  @override
  Widget build(BuildContext context) {
    final orderId = data['orderId']?.toString();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: orderId == null
            ? null
            : () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => Scaffold(
                    backgroundColor: AppColors.background,
                    body: SafeArea(child: OrderDetailView(orderId: orderId, onBack: () => Navigator.of(context).pop())),
                  ),
                )),
        child: Container(
          width: 240,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.orange.withValues(alpha: 0.4)),
          ),
          child: Row(
            children: [
              const Icon(Icons.request_quote_outlined, color: AppColors.orangeDeep),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Lihat & bayar pesanan', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                    Text('#${data['orderNumber'] ?? ''}', style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }
}

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../providers/auth_controller.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/invoice_service.dart';
import '../../theme/app_theme.dart';

/// Preview of an order's invoice PDF (pinch to zoom), with "Simpan" (pick
/// where on the phone) and "Bagikan" (share sheet). Also shows other PDFs of
/// the order (the resi retur label) through [loader] and [title].
class InvoiceScreen extends StatefulWidget {
  final String orderId;

  /// Screen title, and the document's name in its messages ("Invoice").
  final String title;

  /// Loads the PDF; the order's invoice when null.
  final Future<InvoiceFile> Function(String token)? loader;

  const InvoiceScreen({super.key, required this.orderId, this.title = 'Invoice', this.loader});

  @override
  State<InvoiceScreen> createState() => _InvoiceScreenState();
}

class _InvoiceScreenState extends State<InvoiceScreen> {
  InvoiceFile? _file;

  /// The pages as pictures.
  List<({Uint8List png, double ratio})> _pages = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final file = await (widget.loader?.call(token) ?? InvoiceService.download(token: token, orderId: widget.orderId));
      if (!mounted) return;
      // Can be saved and shared even if this phone can't draw the preview.
      setState(() => _file = file);
      final pages = <({Uint8List png, double ratio})>[];
      await for (final page in Printing.raster(file.bytes, dpi: 200)) {
        pages.add((png: await page.toPng(), ratio: page.width / page.height));
      }
      if (!mounted) return;
      setState(() => _pages = pages);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = _file == null ? 'Gagal memuat $_name.' : null);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _name => widget.title.toLowerCase();

  Future<void> _run(Future<void> Function(InvoiceFile file) action, String failure) async {
    final file = _file;
    if (file == null || _busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await action(file);
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(failure)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _run((file) async {
        final messenger = ScaffoldMessenger.of(context);
        final saved = await FilePicker.saveFile(
          fileName: file.fileName,
          bytes: file.bytes,
          mimeType: 'application/pdf',
          dialogTitle: 'Simpan ${widget.title}',
        );
        // null: the customer closed the dialog.
        if (saved != null) messenger.showSnackBar(SnackBar(content: Text('${widget.title} tersimpan.')));
      }, 'Gagal menyimpan $_name. Coba lagi.');

  /// [button]: the share button's own context, for its place on screen (iPad).
  Future<void> _share(BuildContext button) {
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    return _run(
      (file) => SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(file.bytes, mimeType: 'application/pdf')],
        fileNameOverrides: [file.fileName],
        subject: file.fileName,
        sharePositionOrigin: origin,
      )),
      'Gagal membagikan $_name. Coba lagi.',
    );
  }

  Widget _message(String text, {VoidCallback? onRetry}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary)),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(onPressed: onRetry, child: const Text('Coba lagi')),
              ],
            ],
          ),
        ),
      );

  Widget _preview() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return _message(_error!, onRetry: _load);
    if (_pages.isEmpty) return _message('Pratinjau tidak bisa ditampilkan di HP ini. ${widget.title} tetap bisa disimpan atau dibagikan.');
    return LayoutBuilder(
      builder: (context, box) => InteractiveViewer(
        // Taller than the screen: dragging scrolls, pinching zooms.
        constrained: false,
        minScale: 1,
        maxScale: 5,
        child: SizedBox(
          width: box.maxWidth,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                for (final page in _pages)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 2))],
                    ),
                    child: AspectRatio(aspectRatio: page.ratio, child: Image.memory(page.png, fit: BoxFit.fill)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _file != null && !_busy;
    return Scaffold(
      backgroundColor: AppColors.surfaceMuted,
      appBar: AppBar(title: Text(widget.title), backgroundColor: AppColors.background, surfaceTintColor: Colors.transparent),
      body: _preview(),
      bottomNavigationBar: Material(
        color: AppColors.surface,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: ready ? _save : null,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Simpan'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Builder(
                    builder: (button) => FilledButton.icon(
                      onPressed: ready ? () => _share(button) : null,
                      style: FilledButton.styleFrom(backgroundColor: AppColors.purple),
                      icon: const Icon(Icons.share_rounded, size: 18),
                      label: const Text('Bagikan'),
                    ),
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

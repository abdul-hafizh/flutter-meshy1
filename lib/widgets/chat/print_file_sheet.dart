import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:stream_chat_flutter/stream_chat_flutter.dart';

import '../../providers/auth_controller.dart';
import '../../providers/cart_controller.dart';
import '../../screens/cart/cart_checkout_screen.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/edit_service_rules_service.dart';
import '../../services/location_gate.dart';
import '../../services/print_file_service.dart';
import '../../services/tax_config.dart';
import '../checkout/shipping_widgets.dart' show rupiahLabel;
import '../no_edit_disclaimer.dart';
import '../../theme/app_theme.dart';
import '../edit_service_option.dart';
import '../gradient_button.dart';

/// "Kirim File Cetak": the customer picks a ready-to-print file (STL, OBJ,
/// 3MF, STEP), optional reference photos, a material and quantity, and sends it to the store in this
/// chat. The file goes to Petope's server (not the chat provider); the
/// store creates the order for it in its dashboard. [fileName]/[file]/[fileSize]
/// pre-fill the file (a file shared to Petope). Resolves to true once sent.
Future<bool> showPrintFileSheet(BuildContext context, {required String merchantId, String? fileName, XFile? file, int? fileSize}) async {
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _PrintFileSheet(merchantId: merchantId, initialFileName: fileName, initialFile: file, initialSize: fileSize),
  );
  return sent == true;
}

class _PrintFileSheet extends StatefulWidget {
  final String merchantId;
  final String? initialFileName;
  final XFile? initialFile;
  final int? initialSize;

  const _PrintFileSheet({required this.merchantId, this.initialFileName, this.initialFile, this.initialSize});

  @override
  State<_PrintFileSheet> createState() => _PrintFileSheetState();
}

class _PrintFileSheetState extends State<_PrintFileSheet> {
  final TextEditingController _notes = TextEditingController();
  List<String> _materials = [];
  String? _material;
  int _quantity = 1;
  bool _editService = true;

  /// Set after a send without jasa edit while the rules require it.
  bool _showEditError = false;

  /// Aturan Jasa Edit from the admin (multicolour-only until loaded).
  EditServiceRules _editRules = EditServiceRules.fallback;

  /// A .3mf counts as multicolour, any other file as single colour.
  /// STL/3MF: priced automatically, bought straight from the chat card.
  bool get _autoPriced => RegExp(r'\.(stl|3mf)$', caseSensitive: false).hasMatch(_fileName ?? '');

  bool get _editRequired =>
      _fileName != null && _editRules.requiredFor('PRINT_FILE', EditServiceRules.printFileColorType(_fileName));
  String? _fileName;

  /// The picked file, read straight from storage when sending (not loaded into memory).
  XFile? _file;
  int _fileSize = 0;
  bool _picking = false;
  bool _sending = false;
  /// Shown inside the sheet — a SnackBar would sit behind this full-height sheet.
  String? _error;
  final List<ReferenceImage> _images = [];

  @override
  void initState() {
    super.initState();
    if (widget.initialFileName != null && widget.initialFile != null) {
      _fileName = widget.initialFileName;
      _file = widget.initialFile;
      _fileSize = widget.initialSize ?? 0;
    }
    _loadMaterials();
    _loadEditRules();
  }

  Future<void> _loadEditRules() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    try {
      final rules = await EditServiceRulesService.fetch(token: token);
      if (mounted) setState(() => _editRules = rules);
    } catch (_) {
      // Keep the fallback; the server checks the real rules anyway.
    }
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _loadMaterials() async {
    final token = context.read<AuthController>().token;
    if (token == null) return;
    try {
      final materials = await PrintFileService.materials(token: token);
      if (!mounted) return;
      setState(() {
        _materials = materials;
        // Default bahan: PLA (yang namanya persis PLA dulu, lalu yang diawali PLA).
        _material ??= materials.where((m) => m.trim().toUpperCase() == 'PLA').firstOrNull ??
            materials.where((m) => m.trim().toUpperCase().startsWith('PLA')).firstOrNull;
      });
    } catch (_) {
      // Material stays optional — the store can confirm it in the chat.
    }
  }

  void _toast(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _pickFile() async {
    setState(() => _picking = true);
    try {
      // FileType.any: Android doesn't know MIME types for .stl/.3mf, so a
      // custom filter would grey those files out — the extension is checked here.
      final file = await FilePicker.pickFile(type: FileType.any);
      if (file == null) return;
      final ext = (file.extension ?? '').toLowerCase();
      if (!PrintFileService.allowedExtensions.contains(ext)) {
        _toast('Pilih file STL, OBJ, 3MF, atau STEP.');
        return;
      }
      final size = await file.length() ?? 0;
      if (size > PrintFileService.maxBytes) {
        _toast('Ukuran file terlalu besar.');
        return;
      }
      if (!mounted) return;
      setState(() {
        _fileName = file.name;
        _file = file.xFile;
        _fileSize = size;
      });
    } catch (_) {
      _toast('Gagal membuka file.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _addImages() async {
    final room = PrintFileService.maxImages - _images.length;
    if (room <= 0) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Ambil foto'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Pilih dari galeri'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final picker = ImagePicker();
      final picked = source == ImageSource.camera
          ? [?await picker.pickImage(source: source, imageQuality: 85, maxWidth: 1600, maxHeight: 1600)]
          : await picker.pickMultiImage(imageQuality: 85, maxWidth: 1600, maxHeight: 1600, limit: room > 1 ? room : null);
      final added = <ReferenceImage>[];
      for (final file in picked.take(room)) {
        final name = file.name.contains('.') ? file.name : '${file.name}.jpg';
        added.add(ReferenceImage(bytes: await file.readAsBytes(), fileName: name));
      }
      if (mounted && added.isNotEmpty) setState(() => _images.addAll(added));
    } catch (_) {
      _toast('Gagal membuka gambar.');
    }
  }

  Future<void> _send() async {
    final token = context.read<AuthController>().token;
    final file = _file;
    final name = _fileName;
    if (token == null || file == null || name == null) return;
    if (_editRequired && !_editService) {
      setState(() => _showEditError = true);
      _toast(EditServiceRules.printFileColorType(name) == 'MULTI'
          ? 'File 3MF (multicolor) wajib memakai jasa edit. Centang "Gunakan jasa edit" untuk melanjutkan.'
          : 'File siap print wajib memakai jasa edit. Centang "Gunakan jasa edit" untuk melanjutkan.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final message = await PrintFileService.send(
        token: token,
        merchantId: widget.merchantId,
        file: file,
        fileSize: _fileSize > 0 ? _fileSize : await file.length(),
        fileName: name,
        materialName: _material,
        quantity: _quantity,
        notes: _notes.text,
        editService: _editService,
        images: _images,
      );
      if (!mounted) return;
      _toast(message);
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Gagal mengirim file. Coba lagi.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 18, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Kirim File Siap Print',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 4),
            const Text(
              'File STL, OBJ, 3MF, atau STEP. Toko akan menghitung berat & membuatkan pesanannya, '
              'lalu pesanan muncul di menu Pesanan untuk kamu bayar.',
              style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _picking || _sending ? null : _pickFile,
              icon: _picking
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Icon(_fileName == null ? Icons.upload_file_rounded : Icons.check_circle_rounded),
              label: Text(
                _fileName == null ? 'Pilih File' : '$_fileName (${PrintFileService.sizeLabel(_fileSize)})',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.purple,
                side: const BorderSide(color: AppColors.purple),
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'Gambar Referensi (opsional, maks. ${PrintFileService.maxImages})',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 2),
            const Text(
              'Foto contoh hasil, warna, atau detail yang kamu mau — membantu toko memahami pesananmu.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (i, img) in _images.indexed)
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.memory(img.bytes, width: 72, height: 72, fit: BoxFit.cover),
                      ),
                      Positioned(
                        top: -6,
                        right: -6,
                        child: GestureDetector(
                          onTap: _sending ? null : () => setState(() => _images.removeAt(i)),
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: const BoxDecoration(color: Colors.black87, shape: BoxShape.circle),
                            child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                if (_images.length < PrintFileService.maxImages)
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _sending ? null : _addImages,
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceMuted,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_photo_alternate_outlined, color: AppColors.purple),
                          SizedBox(height: 2),
                          Text('Tambah', style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            const Text('Bahan', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in _materials)
                  ChoiceChip(
                    label: Text(m),
                    selected: _material == m,
                    onSelected: (v) => setState(() => _material = v ? m : null),
                    selectedColor: AppColors.purple.withValues(alpha: 0.15),
                  ),
                if (_materials.isEmpty)
                  const Text('Bahan bisa didiskusikan dengan toko.', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Jumlah', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                const Spacer(),
                IconButton(
                  onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
                  icon: const Icon(Icons.remove_circle_outline_rounded),
                  color: AppColors.purple,
                ),
                Text('$_quantity', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                IconButton(
                  onPressed: _quantity < 999 ? () => setState(() => _quantity++) : null,
                  icon: const Icon(Icons.add_circle_outline_rounded),
                  color: AppColors.purple,
                ),
              ],
            ),
            TextField(
              controller: _notes,
              maxLength: 500,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: 'Catatan (warna, infill, ukuran, dll) — opsional',
                filled: true,
                fillColor: AppColors.surfaceMuted,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 6),
            EditServiceOption(
              value: _editService,
              onChanged: (v) => setState(() => _editService = v),
              required: _editRequired,
              showError: _showEditError,
              description: _editRules.printFileFee > 0 && _autoPriced
                  ? 'Toko akan mengedit file sesuai catatanmu. Tarif jasa edit ${rupiahLabel(TaxConfig.withPpn(_editRules.printFileFee))} '
                      'ditambahkan ke harga — kamu bisa langsung checkout dari chat setelah harganya dihitung.'
                  : _editRules.printFileFee > 0
                      ? 'Toko akan mengedit file sesuai catatanmu. Tarif jasa edit '
                          '${rupiahLabel(TaxConfig.withPpn(_editRules.printFileFee))} ditambahkan ke penawaran harga dari toko.'
                      : 'Toko akan mengedit file sesuai catatanmu. Tarif jasa edit ditambahkan ke harga pesanan.',
            ),
            if (!_editService) const NoEditDisclaimer(),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.error_outline_rounded, color: Colors.red, size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 13))),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            GradientButton(
              label: _sending ? 'Mengirim...' : 'Kirim ke Toko',
              icon: Icons.send_rounded,
              onPressed: _file != null && !_sending ? _send : null,
            ),
          ],
        ),
      ),
    );
  }
}

/// Renders `PRINT_FILE` attachments (a file sent via [showPrintFileSheet]).
/// The file itself stays on Petope's server; the card shows what was sent.
class PrintFileAttachmentBuilder extends StreamAttachmentWidgetBuilder {
  const PrintFileAttachmentBuilder();

  @override
  bool canHandle(Message message, Map<String, List<Attachment>> attachments) {
    final items = attachments['PRINT_FILE'];
    return items != null && items.isNotEmpty;
  }

  @override
  Widget? build(BuildContext context, Message message, Map<String, List<Attachment>> attachments) {
    final items = attachments['PRINT_FILE']!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [for (final a in items) _PrintFileCard(attachment: a)],
    );
  }
}

class _PrintFileCard extends StatelessWidget {
  final Attachment attachment;

  const _PrintFileCard({required this.attachment});

  @override
  Widget build(BuildContext context) {
    final data = attachment.extraData;
    final name = data['fileName']?.toString() ?? 'File cetak';
    final size = data['fileSize'] is num ? PrintFileService.sizeLabel((data['fileSize'] as num).toInt()) : null;
    final material = data['materialName']?.toString();
    final qty = data['quantity']?.toString() ?? '1';
    final notes = data['notes']?.toString();
    final editService = data['editServiceRequested'] == true;
    final printFileId = data['printFileId']?.toString();
    final imageIds = (data['imageIds'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();
    final token = context.read<AuthController>().token;
    return Container(
      width: 260,
      margin: const EdgeInsets.all(4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'FILE SIAP PRINT',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.purple, letterSpacing: 0.4),
                ),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  [?size, material != null ? 'Bahan $material' : 'Bahan belum dipilih', '$qty pcs'].join(' · '),
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                ),
                if (notes != null && notes.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '“$notes”',
                      style: const TextStyle(fontSize: 11.5, fontStyle: FontStyle.italic, color: AppColors.textSecondary),
                    ),
                  ),
                if (editService)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      '✏️ Memakai jasa edit',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.orange),
                    ),
                  ),
                if (printFileId != null && token != null)
                  _PrintFileEstimateLine(printFileId: printFileId, token: token, material: material, quantity: int.tryParse(qty) ?? 1),
                if (printFileId != null && imageIds.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  ReferenceImageStrip(printFileId: printFileId, imageIds: imageIds, token: token, size: 44),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The file's automatic estimate under the chat card: size from the file,
/// ± grams (Setting Slicer) and the price for the chosen material (else the
/// cheapest). Asks again while the backend is still working on it.
class _PrintFileEstimateLine extends StatefulWidget {
  final String printFileId;
  final String token;
  final String? material;
  final int quantity;

  const _PrintFileEstimateLine({required this.printFileId, required this.token, required this.material, required this.quantity});

  @override
  State<_PrintFileEstimateLine> createState() => _PrintFileEstimateLineState();
}

class _PrintFileEstimateLineState extends State<_PrintFileEstimateLine> {
  Map<String, dynamic>? _e;
  Map<String, dynamic>? _auto;
  int _tries = 0;
  bool _disposed = false;
  bool _adding = false;
  bool _buying = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _load() async {
    final data = await PrintFileService.details(token: widget.token, printFileId: widget.printFileId);
    if (_disposed) return;
    final e = data?['Estimate'] is Map<String, dynamic> ? data!['Estimate'] as Map<String, dynamic> : null;
    setState(() {
      _e = e;
      _auto = data?['AutoOrder'] is Map<String, dynamic> ? data!['AutoOrder'] as Map<String, dynamic> : null;
    });
    final status = e?['Status'];
    // Still being analysed: ask again for up to ~3 minutes.
    if ((status == null || status == 'PENDING') && _tries++ < 45) {
      await Future<void>.delayed(const Duration(seconds: 4));
      if (!_disposed) _load();
    }
  }

  /// Into the cart at the automatic price; [checkout] = then straight to checkout with just this file.
  Future<void> _buy({required bool checkout}) async {
    if (checkout && (!await LocationGate.ensureEnabled(context) || !mounted)) return;
    setState(() => checkout ? _buying = true : _adding = true);
    final messenger = ScaffoldMessenger.of(context);
    final cart = context.read<CartController>();
    try {
      final result = await PrintFileService.addToCart(token: widget.token, printFileId: widget.printFileId);
      if (!mounted) return;
      if (result.count != null) cart.setCount(result.count!);
      setState(() => _auto = {...?_auto, 'State': 'IN_CART'});
      if (checkout) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => CartCheckoutScreen(cartItemIds: [result.cartItemId])),
        );
        unawaited(cart.refresh(widget.token));
        if (mounted) unawaited(_load());
      } else {
        messenger.showSnackBar(SnackBar(content: Text(result.message)));
      }
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      if (mounted) unawaited(_load());
    } finally {
      if (mounted) setState(() => checkout ? _buying = false : _adding = false);
    }
  }

  /// Buy straight away (STL/3MF priced automatically), or where it stands now.
  Widget? _autoOrderSection() {
    final a = _auto;
    if (a == null) return null;
    final state = a['State']?.toString();
    if (state == 'ORDERED') {
      return const Text('🧾 Sudah dipesan — lihat di menu Pesanan.',
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.success));
    }
    if (state == 'QUOTED') {
      return const Text('Toko sudah mengirim penawaran harga untuk file ini — lihat penawarannya di chat.',
          style: TextStyle(fontSize: 11, color: AppColors.textSecondary));
    }
    if (a['Available'] != true) {
      final reason = a['Reason']?.toString();
      if (a['Pending'] == true || reason == null) return null;
      return Text(reason, style: const TextStyle(fontSize: 10.5, color: AppColors.textFaint));
    }
    final subtotal = (a['Subtotal'] as num?)?.round() ?? 0;
    final price = rupiahLabel(TaxConfig.withPpn(subtotal));
    final fee = (a['EditServiceFee'] as num?)?.round() ?? 0;
    final inCart = state == 'IN_CART';
    final busy = _adding || _buying;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(price, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppColors.orangeDeep)),
        Text(
          [
            '${a['Quantity'] ?? 1} pcs · ${a['MaterialName'] ?? ''}',
            if (fee > 0) 'termasuk jasa edit',
            'belum termasuk ongkir',
          ].join(' · '),
          style: const TextStyle(fontSize: 10.5, color: AppColors.textFaint),
        ),
        if (inCart)
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Text('✅ Sudah di keranjang', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppColors.success)),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (!inCart) ...[
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  onPressed: busy ? null : () => _buy(checkout: false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.purple,
                    side: const BorderSide(color: AppColors.purple),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    minimumSize: const Size(0, 46),
                  ),
                  child: _adding
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.add_shopping_cart_rounded, size: 18),
                            Text('Keranjang', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                          ],
                        ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              flex: 3,
              child: ElevatedButton(
                onPressed: busy ? null : () => _buy(checkout: true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.orangeDeep,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
                  minimumSize: const Size(0, 46),
                ),
                child: _buying
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(inCart ? 'Checkout Sekarang' : 'Beli Sekarang',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                          Text(price, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _num(dynamic v, {int digits = 2}) {
    final n = v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    if (n == null) return '?';
    final fixed = n.toStringAsFixed(digits).replaceAll('.', ',');
    return digits == 0 ? fixed : fixed.replaceFirst(RegExp(r',?0+$'), '');
  }

  @override
  Widget build(BuildContext context) {
    final e = _e;
    const style = TextStyle(fontSize: 11.5, color: AppColors.textSecondary);
    final status = e?['Status'];
    if (e == null || status == null || status == 'PENDING') {
      return const Padding(
        padding: EdgeInsets.only(top: 4),
        child: Text('Menghitung estimasi harga…', style: style),
      );
    }
    final preview = e['HasPreview'] == true ? _PreviewImage(printFileId: widget.printFileId, token: widget.token) : null;
    final auto = _autoOrderSection();
    if (status != 'DONE') {
      if (auto == null) return preview ?? const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [?preview, const SizedBox(height: 4), auto]),
      );
    }
    final autoPriced = _auto?['Available'] == true;

    final prices = (e['Prices'] as List<dynamic>? ?? []).whereType<Map<String, dynamic>>().where((p) => p['UnitPrice'] is num).toList();
    final chosen = widget.material == null
        ? null
        : prices.where((p) => '${p['Material']}'.toUpperCase() == widget.material!.toUpperCase()).firstOrNull;
    prices.sort((a, b) => (a['UnitPrice'] as num).compareTo(b['UnitPrice'] as num));
    final qty = widget.quantity < 1 ? 1 : widget.quantity;
    final priceText = chosen != null
        ? 'Estimasi ${rupiahLabel(((chosen['UnitPrice'] as num) * qty).round())}'
        : prices.isNotEmpty
            ? 'Estimasi mulai ${rupiahLabel(((prices.first['UnitPrice'] as num) * qty).round())} (${prices.first['Material']})'
            : null;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ?preview,
          Text(
            '${_num(e['DepthMm'], digits: 1)} × ${_num(e['WidthMm'], digits: 1)} × ${_num(e['HeightMm'], digits: 1)} mm · ± ${_num(e['WeightGrams'])} g',
            style: style,
          ),
          if (autoPriced || _auto?['State'] == 'ORDERED') ...[
            const SizedBox(height: 6),
            ?auto,
          ] else ...[
            if (priceText != null)
              Text(priceText, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.purple)),
            const Text('Harga final ditentukan toko.', style: TextStyle(fontSize: 10.5, color: AppColors.textFaint)),
            if (auto != null) ...[const SizedBox(height: 2), auto],
          ],
        ],
      ),
    );
  }
}

/// The print file's preview image (a 3MF's own thumbnail, or drawn by the
/// backend from the mesh). Tap to view it larger.
class _PreviewImage extends StatelessWidget {
  final String printFileId;
  final String token;

  const _PreviewImage({required this.printFileId, required this.token});

  Widget _image({double? side, BoxFit fit = BoxFit.cover}) => Image.network(
        PrintFileService.previewUrl(printFileId),
        headers: {'Authorization': 'Bearer $token'},
        width: side,
        height: side,
        fit: fit,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: GestureDetector(
        onTap: () => showDialog<void>(
          context: context,
          builder: (ctx) => Dialog(
            insetPadding: const EdgeInsets.all(16),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                InteractiveViewer(child: _image(fit: BoxFit.contain)),
                Positioned(
                  top: 4,
                  right: 4,
                  child: IconButton(onPressed: () => Navigator.of(ctx).pop(), icon: const Icon(Icons.close_rounded)),
                ),
              ],
            ),
          ),
        ),
        child: ClipRRect(borderRadius: BorderRadius.circular(10), child: _image(side: 120)),
      ),
    );
  }
}

/// Thumbnails of a print file's reference photos (tap to view full size).
class ReferenceImageStrip extends StatelessWidget {
  final String printFileId;
  final List<String> imageIds;
  final String? token;
  final double size;

  const ReferenceImageStrip({super.key, required this.printFileId, required this.imageIds, required this.token, this.size = 56});

  Widget _image(String id, {BoxFit fit = BoxFit.cover, double? side}) => Image.network(
        PrintFileService.imageUrl(printFileId, id),
        headers: token != null ? {'Authorization': 'Bearer $token'} : null,
        width: side,
        height: side,
        fit: fit,
        errorBuilder: (_, _, _) => SizedBox(
          width: side,
          height: side,
          child: const Center(child: Icon(Icons.broken_image_outlined, color: AppColors.textFaint)),
        ),
      );

  void _open(BuildContext context, String id) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            InteractiveViewer(child: _image(id, fit: BoxFit.contain)),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(onPressed: () => Navigator.of(ctx).pop(), icon: const Icon(Icons.close_rounded)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final id in imageIds)
          GestureDetector(
            onTap: () => _open(context, id),
            child: ClipRRect(borderRadius: BorderRadius.circular(8), child: _image(id, side: size)),
          ),
      ],
    );
  }
}

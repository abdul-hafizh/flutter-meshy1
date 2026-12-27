import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:provider/provider.dart';

import '../models/nearby_merchant.dart';
import '../services/merchant_service.dart';
import '../providers/auth_controller.dart';
import '../providers/active_address_controller.dart';
import '../providers/cart_controller.dart';
import '../providers/chat_controller.dart';
import '../services/play_billing_service.dart';
import '../services/print_file_service.dart';
import '../services/push_service.dart';
import '../services/shared_file_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_bottom_nav.dart';
import '../widgets/chat/print_file_sheet.dart';
import '../widgets/store_picker.dart';
import 'chat/open_store_chat.dart';
import 'create_screen.dart';
import 'home_screen.dart';
import 'market_screen.dart';
import 'orders_screen.dart';
import 'profile_screen.dart';

/// Photos shared to Petope go to the prompt screen (Produk via gambar).
const _kSharedImageExtensions = {'jpg', 'jpeg', 'png', 'webp', 'heic', 'heif'};

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  final _homeKey = GlobalKey<HomeScreenState>();
  final _marketKey = GlobalKey<MarketScreenState>();
  final _ordersKey = GlobalKey<OrdersScreenState>();
  final _createKey = GlobalKey<CreateScreenState>();

  @override
  void initState() {
    super.initState();
    // Listens for Google Play token purchases app-wide and finishes any left
    // unconfirmed by the backend last time (see PlayBillingService).
    PlayBillingService.instance.start(context.read<AuthController>());
    // Cart badge on the home header.
    context.read<CartController>().refresh(context.read<AuthController>().token);
    // Delivery address shown on the home screen (default = main address).
    context.read<ActiveAddressController>().load(context.read<AuthController>().token);
    // "Bagikan ke Petope": a file shared before or after signing in.
    SharedFileService.pending.addListener(_onSharedFile);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSharedFile());
    // Push notifications: this phone's token to the backend; a tapped one opens its order.
    PushService.register(context.read<AuthController>().token);
    PushService.pendingOrderId.addListener(_onPushOrder);
    PushService.pendingChatId.addListener(_onPushChat);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onPushOrder();
      _onPushChat();
    });
    // Chat realtime (messages, read receipts, online status, unread badge).
    final token = context.read<AuthController>().token;
    if (token != null) context.read<ChatController>().start(token);
  }

  /// A tapped chat notification: that chat, on top of whatever is open.
  Future<void> _onPushChat() async {
    final chatId = PushService.pendingChatId.value;
    if (chatId == null || !mounted) return;
    PushService.pendingChatId.value = null;
    await openChatById(context, chatId);
  }

  /// A tapped push notification about an order: the Pesanan tab with that order open.
  Future<void> _onPushOrder() async {
    final orderId = PushService.pendingOrderId.value;
    if (orderId == null || !mounted) return;
    PushService.pendingOrderId.value = null;
    // Back to the shell if another page (e.g. a store) is open on top.
    Navigator.of(context).popUntil((route) => route.isFirst);
    _goTo(3);
    await WidgetsBinding.instance.endOfFrame;
    _ordersKey.currentState?.openOrder(orderId);
  }

  @override
  void dispose() {
    SharedFileService.pending.removeListener(_onSharedFile);
    PushService.pendingOrderId.removeListener(_onPushOrder);
    PushService.pendingChatId.removeListener(_onPushChat);
    super.dispose();
  }

  bool _handlingShare = false;

  void _toast(String message) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  /// A file shared from another app. A photo (e.g. from the gallery) goes to
  /// the prompt screen as a reference photo for Produk via gambar. A 3D file
  /// (e.g. a WhatsApp document): pick the store first, then fill in
  /// material/quantity/notes and send it to that store's chat — which then opens.
  Future<void> _onSharedFile() async {
    final file = SharedFileService.pending.value;
    if (file == null || _handlingShare || !mounted) return;
    _handlingShare = true;
    SharedFileService.pending.value = null;
    try {
      if (file.error == 'too_large') {
        _toast('Ukuran file terlalu besar.');
        return;
      }
      if (file.path == null) {
        _toast('File yang dibagikan tidak bisa dibuka.');
        return;
      }
      if (_kSharedImageExtensions.contains(file.extension)) {
        _goTo(1);
        // The prompt tab is built once the shell shows it.
        await WidgetsBinding.instance.endOfFrame;
        final added = await _createKey.currentState?.addSharedImage(path: file.path!, name: file.name);
        if (!mounted) return;
        _toast(added == true
            ? 'Gambar ditambahkan ke Foto Referensi. Pilih toko & lengkapi detailnya, lalu buat desain.'
            : 'Foto Referensi sudah penuh (maks. 4). Hapus salah satu untuk menambah gambar ini.');
        return;
      }
      if (!PrintFileService.allowedExtensions.contains(file.extension)) {
        _toast('Petope menerima gambar (JPG, PNG, WEBP, HEIC) atau file STL, OBJ, 3MF, STEP.');
        return;
      }
      final store = await Navigator.of(context).push<NearbyMerchant>(
        MaterialPageRoute(
          builder: (_) => StorePickerScreen(
            title: 'Kirim File ke Toko',
            subtitle: 'Pilih toko yang akan mencetak "${file.name}". Setelah itu isi bahan & jumlah, lalu file dikirim ke chat toko.',
            scope: MerchantService.scopePrintFile,
          ),
        ),
      );
      if (store == null || !mounted) return;
      final shared = XFile(file.path!, name: file.name);
      final size = await shared.length();
      if (!mounted) return;
      final sent = await showPrintFileSheet(context, merchantId: store.id, fileName: file.name, file: shared, fileSize: size);
      if (sent && mounted) await openStoreChat(context, store.id);
    } catch (_) {
      if (mounted) _toast('Gagal membuka file yang dibagikan.');
    } finally {
      _handlingShare = false;
      // A file shared while this one was open.
      if (SharedFileService.pending.value != null) _onSharedFile();
    }
  }

  void _goTo(int i) {
    final changed = i != _index;
    setState(() => _index = i);
    // Fresh data each time a list tab is opened.
    if (i == 0 && changed) _homeKey.currentState?.reload();
    if (i == 2) _marketKey.currentState?.reload();
    if (i == 3) _ordersKey.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      HomeScreen(key: _homeKey, onCreateTap: () => _goTo(1), onSeeAllTap: () => _goTo(2)),
      CreateScreen(key: _createKey, onCreated: () => _goTo(3)),
      MarketScreen(key: _marketKey),
      OrdersScreen(key: _ordersKey),
      const ProfileScreen(),
    ];

    // System back: close an open order detail first, then return to the
    // home tab; only back on the home tab leaves the app.
    final canExit = _index == 0;
    return PopScope(
      canPop: canExit,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_index == 3 && (_ordersKey.currentState?.handleBack() ?? false)) return;
        _goTo(0);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: IndexedStack(index: _index, children: screens),
        bottomNavigationBar: AppBottomNav(currentIndex: _index, onTap: _goTo),
      ),
    );
  }
}

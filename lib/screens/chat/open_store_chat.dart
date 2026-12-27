import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/physical_order.dart';
import '../../providers/auth_controller.dart';
import '../../services/auth_service.dart' show ApiException;
import '../../services/chat_service.dart';
import '../../services/order_link_service.dart';
import '../../services/push_service.dart';
import 'chat_screen.dart';

/// Opens (creating if needed) the customer's chat with a store and shows it.
/// With [order], that order's card is posted first so the store sees which one
/// it's about (unless it's still among the latest messages).
/// Errors are shown as a snackbar; returns once the chat screen is closed.
Future<void> openStoreChat(BuildContext context, String merchantId, {PhysicalOrder? order}) async {
  final auth = context.read<AuthController>();
  final token = auth.token;
  final userId = auth.user?.id;
  if (token == null) return;
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  try {
    final info = await ChatService.createOrGetChannel(token: token, merchantId: merchantId);
    if (order != null) {
      try {
        await OrderLinkService.send(token: token, channelId: info.channelId, order: order, customerUserId: userId, skipIfRecent: true);
      } catch (_) {
        // The chat still opens; the customer can type the order number.
        messenger.showSnackBar(const SnackBar(content: Text('Kartu pesanan gagal dikirim ke chat.')));
      }
    }
    await navigator.push(MaterialPageRoute(builder: (_) => ChatScreen(channelId: info.channelId, initial: info.channel)));
  } on ApiException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message)));
  } catch (_) {
    messenger.showSnackBar(const SnackBar(content: Text('Gagal membuka chat.')));
  }
}

/// Opens a chat by id (a tapped chat notification).
Future<void> openChatById(BuildContext context, String channelId) async {
  if (PushService.openChatId == channelId) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatScreen(channelId: channelId)));
}

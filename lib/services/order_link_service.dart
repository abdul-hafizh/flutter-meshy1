import '../models/chat.dart';
import '../models/physical_order.dart';
import 'chat_service.dart';
import 'tax_config.dart';

/// Sends an `ORDER_LINK` card (rendered by OrderLinkCard in the app and by
/// the seller dashboard) into a chat.
class OrderLinkService {
  OrderLinkService._();

  /// The first few things ordered: name, quantity and price each (PPN included).
  static List<Map<String, Object?>> _items(PhysicalOrder order, String? customerUserId) => [
        for (final item in order.items.take(3))
          {
            'name': item.product?.name ?? PhysicalOrder(id: order.id, items: [item]).display(customerUserId: customerUserId).title,
            'quantity': item.quantity ?? 1,
            if ((item.unitPrice ?? 0) > 0)
              'price': (order.taxAmount ?? 0) > 0 ? TaxConfig.withPpn(item.unitPrice!) : item.unitPrice,
          },
      ];

  static bool _isCardFor(ChatMessage m, String orderId) =>
      !m.isDeleted && m.attachments.any((a) => a.type == 'ORDER_LINK' && sameUserId(a.data['orderId']?.toString(), orderId));

  /// Posts the order's card. [customerUserId] is the ordering customer (picks
  /// the right title and picture, see PhysicalOrder.display).
  /// - [skipIfShared]: not when the chat's latest page already has one for
  ///   this order (automatic sends — reopening a chat doesn't spam the store).
  /// - [skipIfRecent]: not when one with the order's present status is among
  ///   the last 10 messages ("Chat Penjual" pressed again).
  /// Returns whether a message was sent.
  static Future<bool> send({
    required String token,
    required String channelId,
    required PhysicalOrder order,
    String? customerUserId,
    bool skipIfShared = false,
    bool skipIfRecent = false,
  }) async {
    if (skipIfShared || skipIfRecent) {
      final page = await ChatService.listMessages(token: token, channelId: channelId, limit: 30);
      final messages = page.messages;
      if (skipIfShared && messages.any((m) => _isCardFor(m, order.id))) return false;
      if (skipIfRecent) {
        final recent = messages.skip(messages.length > 10 ? messages.length - 10 : 0);
        final same = recent.any((m) =>
            _isCardFor(m, order.id) &&
            m.attachments.any((a) => a.type == 'ORDER_LINK' && a.data['statusLabel'] == order.statusLabel));
        if (same) return false;
      }
    }

    // Title + picture are snapshotted into the message itself, so both apps
    // can render the card without fetching the order.
    final display = order.display(customerUserId: customerUserId);
    await ChatService.sendMessage(
      token: token,
      channelId: channelId,
      text: '🔗 Pesanan #${order.orderNumber ?? order.id}',
      attachments: [
        ChatAttachment({
          'type': 'ORDER_LINK',
          'orderId': order.id,
          'orderNumber': order.orderNumber,
          'totalAmount': order.totalAmount,
          'title': display.title,
          'thumbnailPath': display.imageUrl,
          'statusLabel': order.statusLabel,
          'orderDate': order.createdAt?.toUtc().toIso8601String(),
          'items': _items(order, customerUserId),
          'itemCount': order.items.length,
          // Same total as the app's order list (without shipping); null until priced.
          'payableAmount': order.isPriced ? order.payableItemAmount : null,
        }),
      ],
    );
    return true;
  }
}

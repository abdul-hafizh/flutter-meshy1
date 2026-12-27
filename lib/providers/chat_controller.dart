import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../services/api_config.dart';
import '../services/chat_service.dart';

/// One live event from the chat socket (or 'reconnected', local).
class ChatEvent {
  final String type;
  final Map<String, dynamic> data;

  const ChatEvent(this.type, this.data);

  String? get channelId => data['channelId']?.toString();
}

/// The app's one realtime chat connection (api-meshy Socket.IO on /socket.io).
///
/// Connected while the user is signed in and the app is on screen; it's
/// dropped when the app goes to the background, so the server sends a push
/// notification instead (it only pushes to people with no open connection).
/// Screens listen to [events]; the unread badge reads [totalUnread].
class ChatController extends ChangeNotifier with WidgetsBindingObserver {
  io.Socket? _socket;
  String? _token;
  bool _connected = false;
  bool _everConnected = false;
  int _totalUnread = 0;
  bool _observing = false;
  final _events = StreamController<ChatEvent>.broadcast();

  bool get isConnected => _connected;
  int get totalUnread => _totalUnread;
  Stream<ChatEvent> get events => _events.stream;

  static String get _origin {
    final base = ApiConfig.baseUrl;
    return base.endsWith('/api') ? base.substring(0, base.length - 4) : base;
  }

  /// Call once signed in (MainShell). Safe to call again with a new token.
  void start(String token) {
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    if (_token == token && _socket != null) return;
    _token = token;
    _disposeSocket();
    _connect();
    refreshUnread();
  }

  /// Sign-out: drop the connection and forget the badge.
  Future<void> disconnect() async {
    _token = null;
    _disposeSocket();
    _totalUnread = 0;
    _everConnected = false;
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
    notifyListeners();
  }

  Future<void> refreshUnread() async {
    final token = _token;
    if (token == null) return;
    try {
      _setUnread(await ChatService.unreadTotal(token: token));
    } catch (_) {
      // Keeps the last known count.
    }
  }

  /// Lets the chat screen zero the badge for a chat it has just read.
  void setUnread(int total) => _setUnread(total);

  void emitTyping(String channelId, bool typing) => _socket?.emit('typing', {'channelId': channelId, 'typing': typing});

  void _setUnread(int n) {
    if (n == _totalUnread) return;
    _totalUnread = n;
    notifyListeners();
  }

  void _connect() {
    final token = _token;
    if (token == null) return;
    final socket = io.io(
      _origin,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuth({'token': token})
          .enableForceNew()
          .enableReconnection()
          .disableAutoConnect()
          .build(),
    );
    socket.onConnect((_) {
      _connected = true;
      notifyListeners();
      if (_everConnected) {
        refreshUnread();
        _events.add(const ChatEvent('reconnected', {}));
      }
      _everConnected = true;
    });
    socket.onDisconnect((_) {
      _connected = false;
      notifyListeners();
    });
    for (final type in const ['message.new', 'message.updated', 'read', 'typing', 'presence']) {
      socket.on(type, (data) {
        if (data is! Map) return;
        final map = Map<String, dynamic>.from(data);
        final total = map['totalUnread'];
        if (total is num) _setUnread(total.toInt());
        _events.add(ChatEvent(type, map));
      });
    }
    socket.connect();
    _socket = socket;
  }

  void _disposeSocket() {
    final s = _socket;
    _socket = null;
    if (s != null) {
      s.clearListeners();
      s.dispose();
    }
    if (_connected) {
      _connected = false;
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_token == null) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _disposeSocket();
    } else if (state == AppLifecycleState.resumed && _socket == null) {
      // onConnect then tells screens to reload what they may have missed.
      _connect();
    }
  }

  @override
  void dispose() {
    _disposeSocket();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _events.close();
    super.dispose();
  }
}

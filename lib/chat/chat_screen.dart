import 'dart:async';
import 'dart:convert';

import 'package:eme_app_sdk/eme_app_sdk.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../config.dart';
import '../embed_bridge.dart';
import '../theme/app_colors.dart';
import '../widgets/agent_status_widgets.dart';
import '../widgets/chat_form_card.dart';
import '../widgets/delta_viewer.dart';
import '../widgets/product_message_card.dart';

/// The sales bot: a single chat with the EME agent. No login, no session
/// list; the visitor chats as a guest id from [SalesbotConfig].
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key});

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  StreamSubscription<ChatMessage>? _socketSubscription;
  String _channelId = '';
  bool _isConnecting = false;
  bool _resyncing = false;
  // The salesperson's profile, as the server sends it on connect.
  String _botName = SalesbotConfig.botName;
  String? _avatarUrl;
  List<ChatMessage> _messages = [];
  // Forms posted but not yet sent back by the server as submitted.
  final Set<String> _sentForms = {};
  final EmbedBridge _embed = EmbedBridge();

  static const _avatarColor = AppColors.primary;

  String get _avatarInitials => _botName
      .split(' ')
      .where((word) => word.isNotEmpty)
      .take(2)
      .map((word) => word[0].toUpperCase())
      .join();

  @override
  void initState() {
    super.initState();
    _embed.listen(_sendFromPage);
    _initChatConnection();
  }

  /// Where this browser keeps the channel of the visitor's chat with the bot.
  String get _channelKey => 'salesbot_channel_${SalesbotConfig.profile}';

  /// Opens a channel with the agent, connects the socket and loads history.
  /// [resume] reopens an earlier channel instead of starting a new one.
  Future<void> _openChannel({
    Map<String, dynamic>? params,
    String? resume,
  }) async {
    final channelId = await ChatSocketService().connectChat(
      null,
      endpoint: SalesbotConfig.connectEndpoint,
      params: {
        'channeltype': SalesbotConfig.channelType,
        if (SalesbotConfig.profile.isNotEmpty)
          'profile': SalesbotConfig.profile,
        // Naming a scenario or function makes the agent greet again, so a
        // resumed chat sends neither.
        'channel': ?resume,
        if (resume == null) ...{
          'currentscenario': SalesbotConfig.scenario,
          'functionname': SalesbotConfig.functionName,
        },
        ...?params,
      },
      onResponse: _showSalesperson,
    );
    if (!mounted) return;
    _saveChannel(channelId);
    if (channelId != _channelId) {
      ChatSocketService().disconnect();
      setState(() {
        _messages = [];
        _channelId = channelId;
      });
    }
    await _connectSocket(channelId);
    await _loadChatHistory(channelId);
  }

  Future<void> _saveChannel(String channelId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_channelKey, channelId);
    } catch (e) {
      // Browsers can block storage in an iframe; the chat just won't resume.
      debugPrint('Could not save the chat channel: $e');
    }
  }

  /// The channel of an earlier visit, if the server still has its messages.
  Future<String?> _savedChannel() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final channelId = prefs.getString(_channelKey);
      if (channelId == null) return null;
      return (await _fetchHistory(channelId)).isEmpty ? null : channelId;
    } catch (e) {
      debugPrint('Could not resume the chat: $e');
      return null;
    }
  }

  /// Takes the header name and avatar from the connect response.
  void _showSalesperson(Map<String, dynamic> response) {
    final salesperson = response['salesperson'];
    if (!mounted || salesperson is! Map) return;
    final name = salesperson['name']?.toString().trim() ?? '';
    final avatar = salesperson['avatar']?.toString() ?? '';
    setState(() {
      if (name.isNotEmpty) _botName = name;
      if (avatar.isNotEmpty) {
        _avatarUrl = Uri.parse(SalesbotConfig.siteRoot)
            .resolve(avatar)
            .toString();
      }
    });
  }

  /// The salesperson's picture, or their initials when there is none.
  Widget _buildAvatar({required double radius, required double fontSize}) {
    final initials = Center(
      child: Text(
        _avatarInitials,
        style: GoogleFonts.plusJakartaSans(
          fontWeight: FontWeight.w700,
          color: _avatarColor,
          fontSize: fontSize,
        ),
      ),
    );
    final url = _avatarUrl;
    return CircleAvatar(
      radius: radius,
      backgroundColor: _avatarColor.withValues(alpha: 0.2),
      child: url == null
          ? initials
          : ClipOval(
              child: Image.network(
                url,
                width: radius * 2,
                height: radius * 2,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => initials,
              ),
            ),
    );
  }

  Future<void> _initChatConnection() async {
    setState(() => _isConnecting = true);
    try {
      await _openChannel(resume: await _savedChannel());
      if (mounted && ChatSocketService().isConnected) _embed.ready();
    } catch (e, stack) {
      debugPrint('Error establishing chat socket: $e');
      AppErrorHandler.recordNonFatal(
        e,
        stack,
        reason: 'Error establishing chat socket in salesbot',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.redAccent,
            content: Text('Could not connect to the chat.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isConnecting = false);
    }
  }

  Future<void> _loadChatHistory(String channelId, {bool scroll = true}) async {
    try {
      final history = await _fetchHistory(channelId);
      if (!mounted) return;
      if (history.isNotEmpty) {
        // Chronological, so the latest messages end up at the bottom.
        history.sort((a, b) => a.createdAt.compareTo(b.createdAt));
        setState(() => _messages = history);
        if (scroll) _scrollToBottom();
      }
    } catch (e, stack) {
      debugPrint('Error loading chat history: $e');
      AppErrorHandler.recordNonFatal(
        e,
        stack,
        reason: 'Error loading chat history in salesbot',
        customKeys: {'channelId': channelId},
      );
    }
  }

  /// Messages of the public channel. The signed-in API does not apply: there
  /// is no login, so this asks the public history endpoint.
  Future<List<ChatMessage>> _fetchHistory(String channelId) async {
    final base = OpenI.instance!.settings.mediadb.replaceAll(
      RegExp(r'/+$'),
      '',
    );
    final response = await DioUtil.dio.get(
      '$base/services/${SalesbotConfig.historyEndpoint}',
      queryParameters: {'channel': channelId},
    );
    dynamic data = response.data;
    if (data is String && data.trim().isNotEmpty) data = jsonDecode(data);
    final list = data is Map
        ? (data['messages'] as List?) ?? const []
        : const [];
    return list
        .map((m) => ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)))
        .toList();
  }

  Future<void> _connectSocket(String channelId) async {
    await ChatSocketService().connect(
      channel: channelId,
      userId: SalesbotConfig.userId,
    );
    _socketSubscription?.cancel();
    _socketSubscription = ChatSocketService().messageStream.listen((
      incomingMsg,
    ) {
      if (incomingMsg.isKeepAlive) return;
      if (!mounted) return;
      if (incomingMsg.channel.isNotEmpty && incomingMsg.channel != channelId) {
        return;
      }

      // The agent builds one reply up from patches of the same message id.
      // Decide before the list grows whether the reader should be kept at
      // the bottom.
      final follow = _isNearBottom();
      late ChatMergeOutcome outcome;
      setState(() => outcome = mergeChatMessage(_messages, incomingMsg));
      switch (outcome) {
        case ChatMergeOutcome.added:
          _scrollToBottom(onlyIf: follow || _isMine(incomingMsg));
        case ChatMergeOutcome.updated:
          _scrollToBottom(onlyIf: follow, animate: false);
        case ChatMergeOutcome.needsReload:
          // A patch was missed; the chat history has the message as saved.
          _resyncHistory(channelId);
        case ChatMergeOutcome.removed:
        case ChatMergeOutcome.ignored:
          break;
      }
    });
  }

  /// Whether the visitor wrote [message]. Not [ChatMessage.isUser], which
  /// needs a signed-in user.
  bool _isMine(ChatMessage message) => message.userId == SalesbotConfig.userId;

  /// Loads the history again after a missed patch, without moving the scroll.
  Future<void> _resyncHistory(String channelId) async {
    if (_resyncing) return;
    _resyncing = true;
    try {
      await _loadChatHistory(channelId, scroll: false);
    } finally {
      _resyncing = false;
    }
  }

  /// Whether the reader is at (or within a bubble's height of) the bottom.
  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    final position = _scrollController.position;
    return position.maxScrollExtent - position.pixels < 120;
  }

  void _scrollToBottom({bool onlyIf = true, bool animate = true}) {
    if (!onlyIf) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final end = _scrollController.position.maxScrollExtent;
      if (animate) {
        _scrollController.animateTo(
          end,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      } else {
        _scrollController.jumpTo(end);
      }
    });
  }

  @override
  void dispose() {
    _socketSubscription?.cancel();
    ChatSocketService().disconnect();
    _embed.dispose();
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _formatTime(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inMinutes < 2) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    final hour = date.hour > 12
        ? date.hour - 12
        : (date.hour == 0 ? 12 : date.hour);
    final period = date.hour >= 12 ? 'PM' : 'AM';
    final minute = date.minute.toString().padLeft(2, '0');
    return '$hour:$minute $period';
  }

  void _sendMessage() {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;
    setState(_messageController.clear);
    _send(text);
  }

  /// A message from a button on the embedding page. Leaves whatever the
  /// visitor is typing alone.
  void _sendFromPage(String text) {
    if (text.trim().isNotEmpty) _send(text.trim());
  }

  void _send(String text) {
    try {
      if (ChatSocketService().isConnected && _channelId.isNotEmpty) {
        ChatSocketService().sendMessage(
          message: text,
          user: SalesbotConfig.userId,
          channel: _channelId,
          command: 'messagereceived',
        );
      }
    } catch (e, stack) {
      debugPrint('Failed to send message over socket: $e');
      AppErrorHandler.recordNonFatal(
        e,
        stack,
        reason: 'Failed to send message over ChatSocketService',
      );
    }
  }

  /// Posts a filled-in form. The server sends the form back as submitted,
  /// and its reply arrives on the socket.
  Future<void> _submitForm(
    ChatMessage message,
    Map<String, dynamic> values,
  ) async {
    setState(() => _sentForms.add(message.messageId));
    try {
      await ChatSocketService().postChatLink(
        SalesbotConfig.formPath,
        channel: _channelId,
        data: {...values, 'formmessageid': message.messageId},
      );
    } catch (e, stack) {
      AppErrorHandler.recordNonFatal(
        e,
        stack,
        reason: 'Error submitting chat form in salesbot',
        customKeys: {'channelId': _channelId},
      );
      if (!mounted) return;
      setState(() => _sentForms.remove(message.messageId));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.redAccent,
          content: Text('Could not send the form. Please try again.'),
        ),
      );
    }
  }

  /// A link in an agent reply (scenario menu): reopens the channel with the
  /// link's parameters so the agent moves to that scenario.
  Future<void> _handleLinkTap(String link, Map<String, dynamic> data) async {
    try {
      await _openChannel(params: data);
    } catch (e, stack) {
      AppErrorHandler.recordNonFatal(
        e,
        stack,
        reason: 'Error handling chat link tap in salesbot',
        customKeys: {'channelId': _channelId, 'link': link},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? AppColors.darkBg : AppColors.lightBg;
    final surfaceColor = isDark
        ? AppColors.darkSurface
        : AppColors.lightSurface;
    final borderColor = isDark
        ? AppColors.darkCardBorder
        : AppColors.lightCardBorder;

    final scaffold = Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: surfaceColor,
        scrolledUnderElevation: 1,
        titleSpacing: 16,
        title: Row(
          children: [
            _buildAvatar(radius: 19, fontSize: 13),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _botName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  if (_isConnecting)
                    Text(
                      'Connecting...',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppColors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (_embed.isEmbedded)
            IconButton(
              onPressed: _embed.close,
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Close chat',
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 48,
                          color: isDark
                              ? AppColors.textDarkMuted
                              : AppColors.textMuted,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No messages yet!',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: isDark
                                ? AppColors.textDarkSecondary
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 16,
                    ),
                    itemCount: _messages.length,
                    // Keep a bubble's state with its message when the list
                    // changes around it.
                    findChildIndexCallback: (key) {
                      if (key is! ValueKey<String>) return null;
                      final i = _messages.indexWhere(
                        (m) => m.messageId == key.value,
                      );
                      return i < 0 ? null : i;
                    },
                    itemBuilder: (context, index) {
                      final message = _messages[index];
                      return KeyedSubtree(
                        key: ValueKey<String>(message.messageId),
                        child: _buildMessageBubble(message, isDark),
                      );
                    },
                  ),
          ),

          // Chat input
          Container(
            padding: EdgeInsets.fromLTRB(
              12,
              8,
              12,
              MediaQuery.of(context).padding.bottom + 8,
            ),
            decoration: BoxDecoration(
              color: surfaceColor,
              border: Border(top: BorderSide(color: borderColor, width: 1)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    identifier: 'chat_input',
                    child: TextField(
                      controller: _messageController,
                      onSubmitted: (_) => _sendMessage(),
                      decoration: InputDecoration(
                        hintText: 'Type a message...',
                        hintStyle: GoogleFonts.inter(
                          fontSize: 14,
                          color: isDark
                              ? AppColors.textDarkMuted
                              : AppColors.textMuted,
                        ),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        fillColor: isDark
                            ? AppColors.darkBg
                            : AppColors.lightBg,
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Semantics(
                  identifier: 'chat_send',
                  child: IconButton.filled(
                    onPressed: _sendMessage,
                    icon: const Icon(Icons.send_rounded, size: 19),
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.all(12),
                    ),
                    tooltip: 'Send',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    // Key presses stay inside the iframe, so the page cannot see Escape.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _embed.close,
      },
      child: scaffold,
    );
  }

  Widget _buildMessageBubble(ChatMessage message, bool isDark) {
    final isMe = _isMine(message);
    final timeStr = _formatTime(message.createdAt);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: isMe
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: isMe
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!isMe) ...[
                _buildAvatar(radius: 14, fontSize: 10),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: _buildMessageContent(message, isMe, timeStr, isDark),
              ),
            ],
          ),
          if (message.messageRenderType.isProduct &&
              message.product != null) ...[
            Padding(
              padding: EdgeInsets.only(left: isMe ? 0 : 36, top: 4),
              child: ProductMessageCard(product: message.product!, isMe: isMe),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMessageContent(
    ChatMessage message,
    bool isMe,
    String timeStr,
    bool isDark,
  ) {
    switch (message.messageRenderType) {
      case MessageRenderType.asset:
        return _buildAssetCard(message, isMe, timeStr, isDark);
      case MessageRenderType.welcome:
        return _buildWelcomeBubble(message, isMe, timeStr, isDark);
      case MessageRenderType.product:
      case MessageRenderType.text:
      // Tutorials only run in server chat; a user chat shows them as text.
      case MessageRenderType.question:
      case MessageRenderType.answereval:
      case MessageRenderType.agentcomment:
      case MessageRenderType.end:
      case MessageRenderType.progressupdate:
        return _buildStandardBubble(
          message.text,
          isMe,
          timeStr,
          isDark,
          messageId: message.messageId,
          status: message.messageStatus,
        );
      case MessageRenderType.delta:
        return _buildDeltaBubble(
          message.deltaOps,
          isMe,
          timeStr,
          isDark,
          messageId: message.messageId,
          status: message.messageStatus,
        );
      case MessageRenderType.form:
        return _buildFormBubble(message, isMe, timeStr, isDark);
    }
  }

  Widget _buildStandardBubble(
    String text,
    bool isMe,
    String timeStr,
    bool isDark, {
    String? messageId,
    MessageStatus? status,
  }) {
    final failed = status == MessageStatus.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: isMe
            ? AppColors.primary
            : (failed
                  ? AppColors.redAccent.withValues(alpha: isDark ? 0.15 : 0.06)
                  : (isDark ? AppColors.darkSurface : Colors.white)),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(isMe ? 18 : 4),
          bottomRight: Radius.circular(isMe ? 4 : 18),
        ),
        border: isMe
            ? null
            : Border.all(
                color: failed
                    ? AppColors.redAccent
                    : (isDark
                          ? AppColors.darkCardBorder
                          : AppColors.lightCardBorder),
              ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: isMe
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            style: GoogleFonts.inter(
              fontSize: 14,
              color: isMe
                  ? Colors.white
                  : (isDark
                        ? AppColors.textDarkPrimary
                        : AppColors.textPrimary),
            ),
          ),
          if (messageId != null)
            AgentStatusIndicator(id: messageId, status: status),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                timeStr,
                style: GoogleFonts.inter(
                  fontSize: 10,
                  color: isMe
                      ? Colors.white.withValues(alpha: 0.75)
                      : (isDark
                            ? AppColors.textDarkMuted
                            : AppColors.textMuted),
                ),
              ),
              if (isMe) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.done_all_rounded,
                  size: 13,
                  color: Colors.white70,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDeltaBubble(
    List<dynamic> deltas,
    bool isMe,
    String timeStr,
    bool isDark, {
    String? messageId,
    MessageStatus? status,
  }) {
    final failed = status == MessageStatus.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: isMe
            ? AppColors.primary
            : (failed
                  ? AppColors.redAccent.withValues(alpha: isDark ? 0.15 : 0.06)
                  : (isDark ? AppColors.darkSurface : Colors.white)),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(isMe ? 18 : 4),
          bottomRight: Radius.circular(isMe ? 4 : 18),
        ),
        border: isMe
            ? null
            : Border.all(
                color: failed
                    ? AppColors.redAccent
                    : (isDark
                          ? AppColors.darkCardBorder
                          : AppColors.lightCardBorder),
              ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: isMe
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          DeltaViewer(deltaOps: deltas, onLinkTap: _handleLinkTap),
          if (messageId != null)
            AgentStatusIndicator(id: messageId, status: status),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                timeStr,
                style: GoogleFonts.inter(
                  fontSize: 10,
                  color: isMe
                      ? Colors.white.withValues(alpha: 0.75)
                      : (isDark
                            ? AppColors.textDarkMuted
                            : AppColors.textMuted),
                ),
              ),
              if (isMe) ...[
                const SizedBox(width: 4),
                const Icon(
                  Icons.done_all_rounded,
                  size: 13,
                  color: Colors.white70,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFormBubble(
    ChatMessage message,
    bool isMe,
    String timeStr,
    bool isDark,
  ) {
    // A submitted form is shown as its "label: value" lines.
    if (message.formSubmitted) {
      return _buildStandardBubble(
        submittedFormText(message),
        isMe,
        timeStr,
        isDark,
      );
    }
    return ChatFormCard(
      key: ValueKey('chat_form_${message.messageId}'),
      message: message,
      enabled: !_sentForms.contains(message.messageId),
      onSubmit: (values) => _submitForm(message, values),
    );
  }

  Widget _buildWelcomeBubble(
    ChatMessage message,
    bool isMe,
    String timeStr,
    bool isDark,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: _avatarColor.withValues(alpha: isDark ? 0.15 : 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _avatarColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.waving_hand_rounded, size: 16, color: _avatarColor),
              const SizedBox(width: 6),
              Text(
                'WELCOME',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: _avatarColor,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            message.text,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: isDark ? AppColors.textDarkPrimary : AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            timeStr,
            style: GoogleFonts.inter(
              fontSize: 9.5,
              color: isDark ? AppColors.textDarkMuted : AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssetCard(
    ChatMessage message,
    bool isMe,
    String timeStr,
    bool isDark,
  ) {
    final asset = message.asset;
    final cardBg = isDark ? AppColors.darkSurface : Colors.white;

    return Container(
      constraints: const BoxConstraints(maxWidth: 280),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkCardBorder : AppColors.lightCardBorder,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.attachment_rounded,
              color: AppColors.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  asset?.mediaType ?? 'Asset',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? AppColors.textDarkPrimary
                        : AppColors.textPrimary,
                  ),
                ),
                Text(
                  asset?.url ?? 'Media file',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    color: isDark
                        ? AppColors.textDarkMuted
                        : AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

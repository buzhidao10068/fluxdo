import 'package:app_icons/app_icons.dart';

import 'dart:async';

import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:visibility_detector/visibility_detector.dart';

import '../models/nodeloc_message.dart';
import '../l10n/s.dart';
import '../services/nodeloc/nodeloc_api_exception.dart';
import '../services/nodeloc/nodeloc_api_transport.dart';
import '../services/nodeloc/nodeloc_images.dart';
import '../services/nodeloc/nodeloc_messages_controller.dart';
import '../services/nodeloc/nodeloc_messages_service.dart';
import '../utils/time_utils.dart';
import '../widgets/nodeloc/nodeloc_post_content.dart';

/// 展示聊天总览，或打开指定的单人私信、频道与群聊。
class NodeLocMessagesPage extends StatefulWidget {
  const NodeLocMessagesPage({
    super.key,
    required this.createTransport,
    this.username,
    this.chat,
  });
  final NodeLocApiTransport Function(String language) createTransport;
  final String? username;
  final NodeLocChatConversation? chat;

  @override
  State<NodeLocMessagesPage> createState() => _NodeLocMessagesPageState();
}

class _NodeLocMessagesPageState extends State<NodeLocMessagesPage> {
  final _input = TextEditingController();
  String? _language;
  late NodeLocApiTransport _transport;
  late NodeLocMessagesController _controller;
  late NodeLocImages _images;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.localeOf(context).toLanguageTag();
    if (_language != language) _replace(language);
  }

  @override
  void didUpdateWidget(NodeLocMessagesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.createTransport != widget.createTransport ||
        oldWidget.username != widget.username ||
        oldWidget.chat != widget.chat) {
      _replace(_language!);
    }
  }

  void _replace(String language) {
    if (_language != null) _close();
    _input.clear();
    _language = language;
    _transport = widget.createTransport(language);
    final service = NodeLocMessagesService(_transport);
    _images = NodeLocImages(service.session);
    _controller = widget.chat != null
        ? NodeLocChatController(service, widget.chat!)
        : widget.username != null
        ? NodeLocDirectMessagesController(service, widget.username!)
        : NodeLocDirectsController(service);
    _controller.addListener(_changed);
    _refresh();
  }

  void _changed() {
    if (_controller.invalidated) _input.clear();
  }

  Future<void> _refresh() => switch (_controller) {
    NodeLocDirectsController c => c.refresh(),
    NodeLocDirectMessagesController c => c.refresh(),
    NodeLocChatController c => c.refresh(),
    _ => Future<void>.value(),
  };

  void _close() {
    _controller.removeListener(_changed);
    _controller.dispose();
    _images.close(force: true);
    _transport.close(force: true);
  }

  @override
  void dispose() {
    _close();
    _input.dispose();
    super.dispose();
  }

  Future<void> _open(String username) async {
    if (_controller.invalidated || username.trim().isEmpty) return;
    final controller = _controller;
    _input.clear();
    await Navigator.of(context).push<void>(
      InteractionPageRoute(
        builder: (_) => NodeLocMessagesPage(
          createTransport: widget.createTransport,
          username: username.trim(),
        ),
      ),
    );
    if (mounted && identical(controller, _controller)) await _refresh();
  }

  Future<void> _send(NodeLocDirectMessagesController controller) async {
    final raw = _input.text;
    final sent = await controller.send(raw);
    if (mounted &&
        identical(controller, _controller) &&
        sent &&
        _input.text == raw) {
      _input.clear();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) => Scaffold(
      backgroundColor: PageBackgroundScope.contentColor(
        context,
        Theme.of(context).scaffoldBackgroundColor,
      ),
      appBar: AppBar(
        title: Text(
          _controller is NodeLocChatController
              ? (_controller as NodeLocChatController).conversation.name
              : widget.username ?? context.l10n.chat_title,
        ),
        actions: [
          IconButton(
            tooltip: context.l10n.common_refresh,
            onPressed: _controller.canRequest ? _refresh : null,
            icon: const Icon(Symbols.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: _controller.invalidated
            ? AppEmptyState(
                icon: const Icon(Symbols.lock_rounded),
                title: context.l10n.network_unauthorized,
              )
            : Column(
                children: [
                  if (_controller case NodeLocDirectsController c) ...[
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _input,
                              enabled: !c.busy,
                              decoration: InputDecoration(
                                labelText: context.l10n.chat_nodeLocUsername,
                              ),
                              onSubmitted: _open,
                            ),
                          ),
                          TextButton(
                            onPressed: () => _open(_input.text),
                            child: Text(context.l10n.chat_startChat),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: _list(c)),
                  ] else if (_controller
                      case NodeLocDirectMessagesController c) ...[
                    Expanded(child: _messages(c)),
                    if (c.error != null) _error(c.error!, c),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('nodeloc-message-draft'),
                              controller: _input,
                              enabled: !c.sending && c.loaded,
                              minLines: 1,
                              maxLines: 5,
                              maxLength: 10000,
                              decoration: InputDecoration(
                                hintText: context.l10n.chat_inputHint,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: c.canRequest && c.loaded
                                ? () => _send(c)
                                : null,
                            child: c.sending
                                ? const LoadingSpinner.standard()
                                : Text(context.l10n.chat_send),
                          ),
                        ],
                      ),
                    ),
                  ] else if (_controller case NodeLocChatController c) ...[
                    Expanded(child: _chatMessages(c)),
                    if (c.error != null) _error(c.error!, c),
                    if (c.permissionsReady &&
                        c.loaded &&
                        (c.conversation.staffOnly || !c.canCompose))
                      Text(_chatRestriction(c.conversation)),
                    if (c.replyTo case final replyId?) _replyBanner(c, replyId),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('nodeloc-message-draft'),
                              controller: _input,
                              enabled: !c.sending && c.canCompose,
                              maxLines: 5,
                              maxLength: 4000,
                              decoration: InputDecoration(
                                hintText: context.l10n.chat_inputHint,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: c.canRequest && c.canCompose
                                ? () => _sendChat(c)
                                : null,
                            child: c.sending
                                ? const LoadingSpinner.standard()
                                : Text(context.l10n.chat_send),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
      ),
    ),
  );

  Widget _list(NodeLocDirectsController c) => M3eRefreshIndicator(
    onRefresh: c.refresh,
    child: AppLoadingSwitcher(
      identity: c.identity,
      loading:
          c.busy &&
          c.items.isEmpty &&
          c.channels.isEmpty &&
          c.groups.isEmpty &&
          c.nodes.isEmpty,
      loadingBuilder: (_) => const Center(child: LoadingSpinner.standard()),
      child: ListView(
        children: [
          if (c.error != null) _error(c.error!, c),
          if (c.items.isEmpty &&
              c.channels.isEmpty &&
              c.groups.isEmpty &&
              c.nodes.isEmpty &&
              c.error == null &&
              !c.busy)
            AppEmptyState(
              icon: const Icon(Symbols.mail_rounded),
              title: context.l10n.chat_empty,
            ),
          for (final item in c.items)
            ListTile(
              key: ValueKey(item.id),
              title: Text(item.username),
              onTap: () => _open(item.username),
            ),
          for (final item in [...c.channels, ...c.groups, ...c.nodes])
            ListTile(
              key: ValueKey('chat-${item.kind.name}-${item.id}'),
              title: Text(item.name),
              subtitle: item.excerpt == null ? null : Text(item.excerpt!),
              trailing: item.kind == NodeLocChatKind.node
                  ? Text(context.l10n.chat_nodeLocNodeChat)
                  : item.joined
                  ? null
                  : Text(context.l10n.chat_nodeLocJoinRequired),
              onTap: () => _openChat(item),
            ),
          if (c.hasMore)
            TextButton(
              onPressed: c.canRequest ? c.loadMore : null,
              child: c.busy
                  ? const LoadingSpinner.standard()
                  : Text(context.l10n.chat_nodeLocMore),
            ),
          if (c.error != null && c.items.isEmpty)
            TextButton(
              onPressed: c.canRequest ? c.refresh : null,
              child: Text(context.l10n.common_retry),
            ),
        ],
      ),
    ),
  );

  Future<void> _openChat(NodeLocChatConversation chat) async {
    if (_controller.invalidated) return;
    final controller = _controller;
    await Navigator.of(context).push<void>(
      InteractionPageRoute(
        builder: (_) => NodeLocMessagesPage(
          createTransport: widget.createTransport,
          chat: chat,
        ),
      ),
    );
    if (mounted && identical(controller, _controller)) await _refresh();
  }

  Widget _messages(NodeLocDirectMessagesController c) => AppLoadingSwitcher(
    identity: c.identity,
    loading: c.busy && !c.loaded,
    loadingBuilder: (_) => const Center(child: LoadingSpinner.standard()),
    child: !c.loaded
        ? Center(
            child: TextButton(
              onPressed: c.canRequest ? c.refresh : null,
              child: Text(context.l10n.common_retry),
            ),
          )
        : c.messages.isEmpty
        ? AppEmptyState(
            icon: const Icon(Symbols.chat_bubble_outline_rounded),
            title: context.l10n.chat_noMessages,
          )
        : ListView.builder(
            reverse: true,
            itemCount: c.messages.length,
            itemBuilder: (context, index) {
              final message = c.messages[c.messages.length - index - 1];
              return Padding(
                key: ValueKey(message.id),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${message.sender} · ${TimeUtils.formatDetailTime(message.createdAt)}',
                    ),
                    if (message.deleted)
                      Text(context.l10n.chat_messageDeleted)
                    else ...[
                      if (message.reply case final reply?)
                        Text('${reply.sender}: ${reply.excerpt}'),
                      if (message.event != null)
                        Text(context.l10n.chat_nodeLocSystemMessage),
                      NodeLocPostContent(
                        html: message.html,
                        site: _transport.site,
                        images: _images,
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
  );

  Widget _chatMessages(NodeLocChatController c) => AppLoadingSwitcher(
    identity: c.identity,
    loading: c.busy && !c.loaded,
    loadingBuilder: (_) => const Center(child: LoadingSpinner.standard()),
    child: !c.loaded
        ? Center(
            child: TextButton(
              onPressed: c.canRequest ? c.refresh : null,
              child: Text(context.l10n.common_retry),
            ),
          )
        : Column(
            children: [
              if (c.hasMore)
                TextButton(
                  onPressed: c.canRequest ? c.loadMore : null,
                  child: c.busy
                      ? const LoadingSpinner.standard()
                      : Text(context.l10n.chat_nodeLocMore),
                ),
              Expanded(
                child: ListView.builder(
                  reverse: true,
                  itemCount: c.messages.length,
                  itemBuilder: (context, index) {
                    final message = c.messages[c.messages.length - index - 1];
                    return VisibilityDetector(
                      key: ValueKey(
                        'nodeloc-read-${c.conversation.id}-${message.id}',
                      ),
                      onVisibilityChanged: (info) {
                        if (info.visibleFraction >= 0.5) {
                          unawaited(c.markReadUpTo(message.id));
                        }
                      },
                      child: ListTile(
                        key: ValueKey(message.id),
                        title: Text(message.sender),
                        subtitle: message.deleted
                            ? Text(context.l10n.chat_messageDeleted)
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (message.reply case final reply?)
                                    Text('${reply.sender}: ${reply.excerpt}'),
                                  if (message.event != null)
                                    Text(
                                      context.l10n.chat_nodeLocSystemMessage,
                                    ),
                                  NodeLocPostContent(
                                    html: message.html,
                                    site: _transport.site,
                                    images: _images,
                                  ),
                                ],
                              ),
                        onLongPress:
                            c.canCompose && !message.deleted && c.canRequest
                            ? () => setState(() => c.replyTo = message.id)
                            : null,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
  );

  Future<void> _sendChat(NodeLocChatController controller) async {
    final raw = _input.text;
    final sent = await controller.send(raw);
    if (mounted &&
        identical(controller, _controller) &&
        sent &&
        _input.text == raw) {
      _input.clear();
    }
  }

  String _chatRestriction(NodeLocChatConversation chat) {
    final l10n = context.l10n;
    if (!chat.joined) return l10n.chat_nodeLocJoinRequired;
    if (chat.staffOnly) return l10n.chat_nodeLocStaffOnly;
    return switch (chat.deny) {
      'not_member' => l10n.chat_nodeLocJoinRequired,
      'read_only' => l10n.chat_nodeLocReadOnly,
      'muted' => l10n.chat_nodeLocMuted,
      'managers' => l10n.chat_nodeLocManagersOnly,
      'new_member' => l10n.chat_nodeLocNewMember,
      _ => l10n.chat_nodeLocRestricted,
    };
  }

  Widget _replyBanner(NodeLocChatController controller, int messageId) {
    final message = controller.messages
        .where((item) => item.id == messageId)
        .firstOrNull;
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.l10n.chat_replyingTo(message.sender),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: context.l10n.common_cancel,
            onPressed: () => setState(() => controller.replyTo = null),
            icon: const Icon(Symbols.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _error(Object error, NodeLocMessagesController controller) {
    final l10n = context.l10n;
    final title = switch (error) {
      NodeLocApiException(statusCode: 401) => l10n.network_unauthorized,
      NodeLocApiException(statusCode: 403, code: 'blocked') =>
        l10n.chat_nodeLocBlocked,
      NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
      NodeLocApiException(statusCode: 404) => l10n.chat_nodeLocNotFound,
      NodeLocApiException(statusCode: 429) => l10n.network_rateLimited,
      _ => l10n.chat_nodeLocRequestFailed,
    };
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(title),
          if (controller.retryAfter != null) Text(l10n.network_rateLimited),
          if (error is NodeLocApiException) ...[
            if (error.message case final message?) Text(message),
            for (final field in error.fields.entries)
              Text('${field.key}: ${field.value}'),
          ],
        ],
      ),
    );
  }
}

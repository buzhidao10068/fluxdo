import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/nodeloc_topic_detail_page.dart';
import '../../services/nodeloc/nodeloc_api_exception.dart';
import '../../services/nodeloc/nodeloc_api_transport.dart';
import '../../services/nodeloc/nodeloc_user_records_controller.dart';
import '../../utils/time_utils.dart';
import '../common/paged_list_footer.dart';

class NodeLocUserRecords extends StatelessWidget {
  const NodeLocUserRecords({
    super.key,
    required this.controller,
    this.createTransport,
  });

  final NodeLocUserRecordsController controller;
  final NodeLocApiTransport Function(String language)? createTransport;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => M3eRefreshIndicator(
      onRefresh: controller.refresh,
      child: AppLoadingSwitcher(
        identity: controller.identity,
        loading: controller.loading,
        loadingBuilder: (_) => const Center(child: LoadingSpinner.standard()),
        child: _results(context),
      ),
    ),
  );

  Widget _results(BuildContext context) {
    final l10n = context.l10n;
    return CustomScrollView(
      key: ObjectKey(controller.identity),
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        if (controller.isPrivate ||
            (!controller.hasPage && controller.error != null) ||
            (controller.items.isEmpty && !controller.hasMore))
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppEmptyState(
              icon: const Icon(Symbols.person_rounded),
              title: switch (controller.error) {
                _ when controller.isPrivate => l10n.userProfile_activityPrivate,
                NodeLocApiException(statusCode: 401) =>
                  l10n.network_unauthorized,
                NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
                NodeLocApiException(statusCode: 404) =>
                  l10n.user_nodeLocNotFound,
                NodeLocApiException(statusCode: 429) =>
                  l10n.user_nodeLocRecordRateLimited(
                    controller.retryAfterSeconds,
                  ),
                _ when controller.error != null => l10n.common_loadFailed,
                _ => l10n.common_noContent,
              },
              action: controller.error == null
                  ? null
                  : FilledButton(
                      onPressed: controller.retryAfterSeconds == 0
                          ? controller.refresh
                          : null,
                      child: Text(
                        controller.retryAfterSeconds == 0
                            ? l10n.common_retry
                            : l10n.user_nodeLocRecordRateLimited(
                                controller.retryAfterSeconds,
                              ),
                      ),
                    ),
            ),
          )
        else ...[
          SliverList.builder(
            itemCount: controller.items.length,
            itemBuilder: (context, index) {
              final item = controller.items[index];
              return ListTile(
                key: ValueKey((item.isTopic, item.id)),
                title: Text(item.title),
                subtitle: Text(
                  [
                    item.isTopic
                        ? l10n.user_nodeLocRecordTopics
                        : l10n.user_nodeLocRecordPosts,
                    if (item.nodeName != null) item.nodeName!,
                    if (item.createdAt != null)
                      TimeUtils.formatDetailTime(item.createdAt!),
                    if (item.excerpt?.isNotEmpty == true) item.excerpt!,
                  ].join(' · '),
                ),
                onTap: () => Navigator.of(context).push<void>(
                  InteractionPageRoute(
                    builder: (_) => NodeLocTopicDetailPage(
                      topicId: item.topicId,
                      initialPostNumber: item.postNumber,
                      createTransport: createTransport,
                    ),
                  ),
                ),
              );
            },
          ),
          if (controller.hasMore &&
              !controller.busy &&
              controller.error == null &&
              controller.retryAfterSeconds == 0)
            SliverToBoxAdapter(
              child: TextButton(
                onPressed: controller.loadMore,
                child: Text(l10n.common_more),
              ),
            ),
          SliverToBoxAdapter(
            child: controller.retryAfterSeconds > 0
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Center(
                      child: Text(
                        l10n.user_nodeLocRecordRateLimited(
                          controller.retryAfterSeconds,
                        ),
                      ),
                    ),
                  )
                : PagedListFooter(
                    hasMore: controller.hasMore,
                    isLoadingMore: controller.busy,
                    isLoadMoreFailed: controller.error != null,
                    onRetry: controller.loadMore,
                  ),
          ),
        ],
      ],
    );
  }
}

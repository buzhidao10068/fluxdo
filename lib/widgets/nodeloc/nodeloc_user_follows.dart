import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/nodeloc_user_follows.dart';
import '../../services/nodeloc/nodeloc_api_exception.dart';
import '../../services/nodeloc/nodeloc_user_follows_controller.dart';
import '../../utils/time_utils.dart';
import '../common/paged_list_footer.dart';

class NodeLocUserFollows extends StatelessWidget {
  const NodeLocUserFollows({
    super.key,
    required this.controller,
    required this.avatarBuilder,
    required this.onOpenUser,
  });

  final NodeLocUserFollowsController controller;
  final Widget Function(NodeLocFollowUser user) avatarBuilder;
  final ValueChanged<String> onOpenUser;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final l10n = context.l10n;
      final errorText = switch (controller.error) {
        NodeLocApiException(statusCode: 401) => l10n.network_unauthorized,
        NodeLocApiException(statusCode: 403) => l10n.network_forbidden,
        NodeLocApiException(statusCode: 404) => l10n.user_nodeLocNotFound,
        NodeLocApiException(statusCode: 429) => l10n.network_rateLimited,
        _ => l10n.common_loadFailed,
      };
      return M3eRefreshIndicator(
        onRefresh: controller.refresh,
        child: AppLoadingSwitcher(
          identity: controller.identity,
          loading: controller.loading,
          loadingBuilder: (_) => const Center(child: LoadingSpinner.standard()),
          child: CustomScrollView(
            key: ObjectKey(controller.identity),
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (controller.items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppEmptyState(
                    icon: const Icon(Symbols.person_rounded),
                    title: controller.error == null
                        ? l10n.common_noContent
                        : errorText,
                    action: controller.error == null
                        ? null
                        : FilledButton(
                            onPressed: controller.rateLimited || controller.busy
                                ? null
                                : controller.refresh,
                            child: Text(l10n.common_retry),
                          ),
                  ),
                )
              else ...[
                SliverList.builder(
                  itemCount: controller.items.length,
                  itemBuilder: (context, index) {
                    final user = controller.items[index];
                    return ListTile(
                      key: ValueKey(user.username),
                      leading: ClipOval(child: avatarBuilder(user)),
                      title: Text(user.username),
                      subtitle: Text(TimeUtils.formatDetailTime(user.since)),
                      onTap: () => onOpenUser(user.username),
                    );
                  },
                ),
                if (controller.error != null)
                  SliverToBoxAdapter(child: Text(errorText)),
                if (controller.hasMore &&
                    !controller.busy &&
                    controller.error == null)
                  SliverToBoxAdapter(
                    child: TextButton(
                      onPressed: controller.loadMore,
                      child: Text(l10n.common_more),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: PagedListFooter(
                    hasMore: controller.hasMore,
                    isLoadingMore: controller.busy,
                    isLoadMoreFailed: controller.error != null,
                    onRetry: controller.loadMore,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}

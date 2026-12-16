import 'dart:async';

import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../models/nodeloc_poll.dart';
import '../../services/nodeloc/nodeloc_api_exception.dart';
import '../../services/nodeloc/nodeloc_polls_controller.dart';
import '../../utils/time_utils.dart';

class NodeLocPollWidget extends StatelessWidget {
  const NodeLocPollWidget({
    super.key,
    required this.controller,
    required this.name,
    required this.title,
    required this.enabled,
  });

  final NodeLocPollsController controller;
  final String name;
  final String? title;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final strings = context.l10n;
      if (controller.loading) {
        return const Center(child: LoadingSpinner.standard());
      }
      if (controller.loadError case final error?) {
        return Column(
          children: [
            Text(switch (error) {
              FormatException() => strings.nodeLoc_pollInvalid,
              NodeLocApiException(statusCode: 401 || 403) =>
                strings.nodeLoc_voteUnavailable,
              NodeLocApiException(statusCode: 429) =>
                strings.auth_nodeLocRateLimited,
              _ => strings.nodeLoc_voteFailed,
            }),
            TextButton(
              onPressed: controller.limited ? null : controller.retry,
              child: Text(strings.common_retry),
            ),
          ],
        );
      }
      final poll = controller.poll(name);
      if (poll == null) return Text(strings.nodeLoc_pollEmpty);
      return _Ballot(
        key: ObjectKey(poll),
        poll: poll,
        controller: controller,
        title: title,
        enabled: enabled,
      );
    },
  );
}

class _Ballot extends StatefulWidget {
  const _Ballot({
    super.key,
    required this.poll,
    required this.controller,
    required this.title,
    required this.enabled,
  });

  final NodeLocPoll poll;
  final NodeLocPollsController controller;
  final String? title;
  final bool enabled;

  @override
  State<_Ballot> createState() => _BallotState();
}

class _BallotState extends State<_Ballot> {
  late final _selection = widget.poll.chosen.toSet();
  Timer? _deadline;

  @override
  void initState() {
    super.initState();
    final remaining = widget.poll.closesAt?.difference(DateTime.now());
    if (remaining != null && !widget.poll.closed && remaining > Duration.zero) {
      _deadline = Timer(remaining, () => setState(() {}));
    }
  }

  @override
  void dispose() {
    _deadline?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final poll = widget.poll;
    final controller = widget.controller;
    final busy = controller.busy(poll);
    final error = controller.error(poll);
    final editable = widget.enabled && controller.canVote(poll);
    final selection = editable || busy ? _selection : poll.chosen;
    Widget? votes(NodeLocPollOption option) => option.votes == null
        ? null
        : Text(strings.nodeLoc_pollVotes(option.votes!));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.title ?? strings.poll_vote,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (poll.multiple && editable)
          Text(strings.nodeLoc_pollLimit(poll.min, poll.max)),
        if (poll.multiple)
          for (final option in poll.options)
            CheckboxListTile(
              title: Text(option.text),
              secondary: votes(option),
              controlAffinity: ListTileControlAffinity.leading,
              value: selection.contains(option.id),
              onChanged:
                  !editable ||
                      (selection.length >= poll.max &&
                          !selection.contains(option.id))
                  ? null
                  : (checked) => setState(() {
                      if (checked == true) {
                        _selection.add(option.id);
                      } else {
                        _selection.remove(option.id);
                      }
                    }),
            )
        else
          RadioGroup<int>(
            groupValue: selection.firstOrNull,
            onChanged: (id) {
              if (id == null || !editable) return;
              setState(
                () => _selection
                  ..clear()
                  ..add(id),
              );
            },
            child: Column(
              children: [
                for (final option in poll.options)
                  RadioListTile<int>(
                    value: option.id,
                    title: Text(option.text),
                    secondary: votes(option),
                    enabled: editable,
                  ),
              ],
            ),
          ),
        if (poll.voters case final count?) Text(strings.poll_voters(count)),
        if (poll.voted) Text(strings.nodeLoc_pollVoted),
        if (poll.isClosed)
          Text(strings.poll_closed)
        else if (poll.closesAt case final date?)
          Text(strings.nodeLoc_pollCloses(TimeUtils.formatDetailTime(date))),
        if (controller.limited)
          Text(strings.auth_nodeLocRateLimited)
        else if (error != null)
          Text(switch (error) {
            NodeLocApiException(statusCode: 422) =>
              switch (error.fields['option_ids']) {
                String message when message.isNotEmpty => message,
                _ => strings.nodeLoc_pollSelectionError,
              },
            NodeLocApiException(statusCode: 401 || 403) =>
              strings.nodeLoc_voteUnavailable,
            _ => strings.nodeLoc_voteUnconfirmed,
          })
        else if (!editable && !busy && !poll.voted && !poll.isClosed)
          Text(strings.nodeLoc_voteUnavailable),
        if (editable || busy) ...[
          if (poll.publicVoters) Text(strings.nodeLoc_pollPublic),
          if (!poll.allowChange) Text(strings.nodeLoc_pollFinal),
          FilledButton(
            onPressed: editable && poll.accepts(_selection)
                ? () => controller.submit(poll, _selection)
                : null,
            child: busy
                ? const LoadingSpinner.standard()
                : Text(
                    poll.voted ? strings.nodeLoc_pollChange : strings.poll_vote,
                  ),
          ),
        ],
      ],
    );
  }
}

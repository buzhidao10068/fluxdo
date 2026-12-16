import '../utils/time_utils.dart';

typedef NodeLocPollOption = ({int id, String text, int? votes});

final class NodeLocPoll {
  const NodeLocPoll._({
    required this.id,
    required this.postId,
    required this.name,
    required this.options,
    required this.chosen,
    required this.multiple,
    required this.min,
    required this.max,
    required this.closed,
    required this.closesAt,
    required this.voters,
    required this.canVote,
    required this.publicVoters,
    required this.allowChange,
  });

  final int id;
  final int postId;
  final String name;
  final List<NodeLocPollOption> options;
  final Set<int> chosen;
  final bool multiple;
  final int min;
  final int max;
  final bool closed;
  final DateTime? closesAt;
  final int? voters;
  final bool canVote;
  final bool publicVoters;
  final bool allowChange;

  bool get voted => chosen.isNotEmpty;
  bool get isClosed => closed || closesAt?.isAfter(DateTime.now()) == false;

  bool accepts(Set<int> ids) =>
      canVote &&
      !isClosed &&
      ids.length >= min &&
      ids.length <= max &&
      ids.every((id) => options.any((option) => option.id == id)) &&
      (ids.length != chosen.length || !chosen.containsAll(ids));

  factory NodeLocPoll.fromJson(Object? value) {
    const invalid = FormatException('NodeLoc 投票字段无效');
    if (value is! Map<String, dynamic>) throw invalid;
    final id = value['id'];
    final postId = value['post_id'];
    final name = value['name'];
    final rawOptions = value['options'];
    final multiple = value['multiple'];
    final min = value['min'];
    final max = value['max_choices'] ?? value['max'];
    final visible = value['results_visible'];
    final voted = value['voted'];
    final closed = value['closed'];
    if (id is! int ||
        id <= 0 ||
        postId is! int ||
        postId <= 0 ||
        name is! String ||
        name.trim().isEmpty ||
        rawOptions is! List ||
        multiple is! bool ||
        min is! int ||
        min < 1 ||
        max is! int ||
        max < min ||
        max > rawOptions.length ||
        (!multiple && max != 1) ||
        visible is! bool ||
        voted is! bool ||
        closed is! bool) {
      throw invalid;
    }
    DateTime? timestamp(Object? raw) {
      if (raw == null) return null;
      if (raw is! String) throw invalid;
      return TimeUtils.parseUtcTime(raw) ?? (throw invalid);
    }

    int? count(Object? raw) {
      if (!visible || raw == null) return null;
      if (raw is! int || raw < 0) throw invalid;
      return raw;
    }

    final options = <NodeLocPollOption>[];
    final chosen = <int>{};
    final ids = <int>{};
    for (final option in rawOptions) {
      if (option
          case {
            'id': int optionId,
            'text': String text,
            'chosen': bool selected,
          }
          when optionId > 0 && text.trim().isNotEmpty && ids.add(optionId)) {
        options.add((id: optionId, text: text, votes: count(option['votes'])));
        if (selected) chosen.add(optionId);
      } else {
        throw invalid;
      }
    }
    if (voted != chosen.isNotEmpty ||
        (voted && (chosen.length < min || chosen.length > max))) {
      throw invalid;
    }
    final allowChange = value['allow_change_vote'] == true;
    return NodeLocPoll._(
      id: id,
      postId: postId,
      name: name.trim(),
      options: List.unmodifiable(options),
      chosen: Set.unmodifiable(chosen),
      multiple: multiple,
      min: min,
      max: max,
      closed: closed || timestamp(value['closed_at']) != null,
      closesAt: timestamp(value['closes_at'] ?? value['close_at']),
      voters: count(value['voters']),
      canVote:
          (!value.containsKey('can_vote') || value['can_vote'] == true) &&
          (!voted || (allowChange && value['can_change_vote'] == true)),
      publicVoters: value['public_voters'] == true,
      allowChange: allowChange,
    );
  }
}

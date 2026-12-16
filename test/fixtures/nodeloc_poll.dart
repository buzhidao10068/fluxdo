const nodeLocVotedPoll = <String, dynamic>{
  'id': 141,
  'post_id': 1108798,
  'name': 'poll',
  'type': 'regular',
  'min': 1,
  'max': 1,
  'results': 'always',
  'public': true,
  'close_at': null,
  'closed': false,
  'voters': 1,
  'voted': true,
  'results_visible': true,
  'options': [
    {'id': 580, 'text': '1', 'votes': 1, 'chosen': true},
    {'id': 581, 'text': '2', 'votes': 0, 'chosen': false},
  ],
  'multiple': false,
  'max_choices': 1,
  'closes_at': null,
  'closed_at': null,
  'results_visibility': 'always',
  'public_voters': true,
  'allow_change_vote': false,
  'can_change_vote': false,
  'can_close': false,
};

final nodeLocOpenPoll = <String, dynamic>{
  ...nodeLocVotedPoll,
  'voters': 0,
  'voted': false,
  'options': [
    {'id': 580, 'text': '1', 'votes': 0, 'chosen': false},
    {'id': 581, 'text': '2', 'votes': 0, 'chosen': false},
  ],
};

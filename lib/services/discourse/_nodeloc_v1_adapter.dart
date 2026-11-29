part of 'discourse_service.dart';

/// Narrow compatibility layer for the anonymously verified NodeLoc v1 reads.
/// It deliberately has no write/auth methods.
class _NodelocV1Adapter {
  static const _root = '/api/v1';

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static int _int(dynamic value, [int fallback = 0]) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? fallback;

  static Map<String, dynamic> _topic(dynamic raw) {
    final t = _map(raw);
    final id = _int(t['id']);
    final author = t['author'] as String? ?? '';
    final authorId = _int(t['author_id']);
    final authorAvatar = t['author_avatar'] as String? ?? '';
    final node = t['node_slug'] as String? ?? '';
    final replyCount = _int(t['reply_count']);
    return {
      'id': id,
      'title': t['title'] ?? '',
      'slug': t['slug'] ?? '',
      'posts_count': replyCount + 1,
      'reply_count': replyCount,
      'views': _int(t['views']),
      'like_count': _int(t['vote_score']),
      'excerpt': t['excerpt'],
      'image_url': t['image_url'],
      'created_at': t['created_at'],
      'last_posted_at': t['last_posted_at'] ?? t['created_at'],
      'last_poster_username': author,
      'posters': author.isEmpty
          ? const []
          : [
              {
                'user_id': authorId,
                'description': 'Original Poster',
                'extras': '',
                'user': {
                  'id': authorId,
                  'username': author,
                  'avatar_template': authorAvatar,
                },
              },
            ],
      'category_id': node,
      'pinned': t['pinned'] ?? false,
      'closed': t['closed'] ?? false,
      'archived': false,
      'tags': t['tags'] ?? const [],
      'highest_post_number': replyCount + 1,
      'has_accepted_answer': t['solved'] ?? false,
    };
  }

  static Future<TopicListResponse> topics(
    Dio dio, {
    String? node,
    String? cursor,
  }) async {
    final response = await dio.get<dynamic>(
      '$_root/topics',
      queryParameters: {
        'limit': 30,
        if (node != null) 'node': node,
        if (cursor != null) 'cursor': cursor,
      },
      options: Options(extra: const {'skipCsrf': true}),
    );
    final data = _map(response.data);
    final items = data['topics'] is List ? data['topics'] as List : const [];
    return TopicListResponse(
      topics: items.map((item) => Topic.fromJson(_topic(item))).toList(),
      nextCursor: data['next_cursor'] as String?,
    );
  }

  static Future<List<Category>> nodes(Dio dio) async {
    final response = await dio.get<dynamic>(
      '$_root/nodes',
      options: Options(extra: const {'skipCsrf': true}),
    );
    final data = _map(response.data);
    final items = data['nodes'] is List ? data['nodes'] as List : const [];
    return items.map((raw) {
      final n = _map(raw);
      return Category(
        id: _int(n['id']),
        name: n['name'] as String? ?? '',
        slug: n['slug'] as String? ?? '',
        color: n['color'] as String? ?? '000000',
        textColor: 'FFFFFF',
        description: n['description'] as String?,
        parentCategoryId: n['parent_id'] == null ? null : _int(n['parent_id']),
        uploadedLogo: n['logo_url'] as String?,
      );
    }).toList();
  }

  static Future<TopicDetail> topicDetail(
    Dio dio,
    int id, {
    int? after,
    int limit = 30,
  }) async {
    final response = await dio.get<dynamic>(
      '$_root/topics/$id',
      queryParameters: {'limit': limit, if (after != null) 'after': after},
      options: Options(extra: const {'skipCsrf': true}),
    );
    return _topicDetailFromData(_map(response.data), id);
  }

  static TopicDetail topicDetailFromData(Map<String, dynamic> data, int id) =>
      _topicDetailFromData(data, id);

  static TopicDetail _topicDetailFromData(Map<String, dynamic> data, int id) {
    final topic = _map(data['topic']);
    final rawPosts = data['posts'] as List? ?? const [];
    final posts = rawPosts.map((raw) {
      final p = _map(raw);
      final author = p['author'] as String? ?? '';
      return <String, dynamic>{
        'id': _int(p['id']),
        'post_number': _int(p['post_number']),
        'user_id': _int(p['author_id']),
        'username': author,
        'avatar_template': p['author_avatar'] ?? '',
        'cooked': p['html'] ?? '',
        'created_at': p['created_at'],
        'updated_at': p['edited_at'] ?? p['created_at'],
        'post_type': 1,
        'like_count': _int(p['upvotes']) - _int(p['downvotes']),
        'reply_count': _int(p['reply_count']),
        'reply_to_post_number': _int(p['reply_to_post_number']),
        'can_edit': p['can_edit'] ?? false,
        'can_delete': p['can_delete'] ?? false,
        'hidden': p['hidden'] ?? false,
      };
    }).toList();
    return TopicDetail.fromJson({
      'id': _int(topic['id'], id),
      'title': topic['title'] ?? '',
      'slug': topic['slug'] ?? '',
      'posts_count': _int(topic['highest_post_number'], posts.length),
      'category_id': _int(topic['node_id']),
      'closed': topic['closed'] ?? false,
      'archived': false,
      'views': _int(topic['views']),
      'created_at': topic['created_at'],
      'highest_post_number': _int(topic['highest_post_number'], posts.length),
      'nodeloc_next_after': data['next_after'],
      'post_stream': {
        'posts': posts,
        'stream': posts.map((p) => p['id']).toList(),
      },
      'details': {'can_edit': false},
    });
  }

  static Future<Map<String, dynamic>> topicPosts(
    Dio dio,
    int id, {
    required int after,
    int limit = 30,
  }) async {
    final response = await dio.get<dynamic>(
      '$_root/topics/$id',
      queryParameters: {'limit': limit, 'after': after},
      options: Options(extra: const {'skipCsrf': true}),
    );
    return _map(response.data);
  }

  static Future<SearchResult> search(Dio dio, String query, int page) async {
    final response = await dio.get<dynamic>(
      '$_root/search',
      queryParameters: {'q': query, 'offset': (page - 1) * 20, 'limit': 20},
      options: Options(extra: const {'skipCsrf': true}),
    );
    final data = _map(response.data);
    final topics = <int, Map<String, dynamic>>{};
    for (final raw in data['topics'] as List? ?? const []) {
      final t = _map(raw);
      final id = _int(t['id']);
      topics[id] = {
        'id': id,
        'title': t['title'] ?? '',
        'slug': t['slug'] ?? '',
        'category_id': _int(t['node_id'], _int(t['category_id'])),
        'tags': t['tags'] ?? const [],
        'posts_count': _int(t['reply_count']) + 1,
        'views': _int(t['views']),
        'closed': t['closed'] ?? false,
        'archived': false,
      };
    }
    final posts = (data['posts'] as List? ?? const []).map((raw) {
      final p = _map(raw);
      final author = p['author'] as String? ?? '';
      final topic = topics[_int(p['topic_id'])];
      return SearchPost(
        id: _int(p['id']),
        username: author,
        avatarTemplate:
            p['author_avatar'] as String? ?? p['avatar'] as String? ?? '',
        createdAt:
            TimeUtils.parseUtcTime(p['created_at'] as String?) ??
            DateTime.fromMillisecondsSinceEpoch(0),
        likeCount: _int(p['upvotes']),
        blurb: p['excerpt'] as String? ?? p['blurb'] as String? ?? '',
        postNumber: _int(p['post_number'], 1),
        topicTitleHeadline: p['topic_title'] as String?,
        topic: topic == null ? null : SearchTopic.fromJson(topic),
      );
    }).toList();
    final users = (data['users'] as List? ?? const []).map((raw) {
      final u = _map(raw);
      return SearchUser(
        id: _int(u['id']),
        username: u['username'] as String? ?? '',
        name: u['name'] as String?,
        avatarTemplate: u['avatar'] as String? ?? '',
      );
    }).toList();
    // The endpoint returned the same five posts for offsets 0 and 2 in the
    // maintainer's manual check. Until offset semantics are confirmed, don't
    // advertise another page and risk an infinite duplicate-results loop.
    return SearchResult(
      posts: posts,
      users: users,
      groupedResult: GroupedSearchResult(
        term: query,
        morePosts: false,
        moreUsers: false,
        moreCategories: false,
        moreFullPageResults: false,
      ),
    );
  }
}

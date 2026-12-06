import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../models/nodeloc_search.dart';
import 'nodeloc_api_exception.dart';
import 'nodeloc_search_service.dart';

final class NodeLocSearchController extends ChangeNotifier {
  NodeLocSearchController(this._service, {String? node}) : _node = _slug(node) {
    _service.session?.addListener(_onSessionChanged);
  }

  final NodeLocSearchService _service;
  String _query = '';
  String? _node;
  NodeLocSearchType _type = NodeLocSearchType.all;
  Object _identity = Object();
  Map<NodeLocSearchType, List<NodeLocSearchHit>> _groups = const {};
  NodeLocSearchSuggestions? _suggestions;
  int? _nextPage;
  bool _submitted = false;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _isSuggesting = false;
  bool _disposed = false;
  Object? _error;
  Object? _loadMoreError;
  CancelToken? _searchRequest;
  CancelToken? _suggestRequest;
  Timer? _debounce;
  Timer? _cooldown;
  int _retryAfterSeconds = 0;

  String get query => _query;
  String? get node => _node;
  NodeLocSearchType get type => _type;
  Object get identity => _identity;
  Map<NodeLocSearchType, List<NodeLocSearchHit>> get groups => _groups;
  NodeLocSearchSuggestions? get suggestions => _suggestions;
  bool get submitted => _submitted;
  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get isSuggesting => _isSuggesting;
  bool get hasMore => _nextPage != null;
  Object? get error => _error;
  Object? get loadMoreError => _loadMoreError;
  int get retryAfterSeconds => _retryAfterSeconds;

  void setQuery(String value) {
    final query = value.trim();
    if (_disposed || query == _query) return;
    _query = query;
    _reset();
    _scheduleSuggestions();
    notifyListeners();
  }

  Future<void> submit() async {
    if (_disposed || _retryAfterSeconds > 0) return;
    _reset();
    _submitted = _query.isNotEmpty;
    if (_submitted) {
      await _search();
    } else {
      notifyListeners();
    }
  }

  Future<void> refresh() => submit();

  Future<void> setType(NodeLocSearchType value) async {
    if (_disposed || value == _type) return;
    _type = value;
    await _changeFilter();
  }

  Future<void> setNode(String? value) async {
    final node = _slug(value);
    if (_disposed || node == _node) return;
    _node = node;
    await _changeFilter();
  }

  Future<void> _changeFilter() async {
    final wasSubmitted = _submitted;
    _reset();
    _submitted = wasSubmitted;
    if (_submitted && _retryAfterSeconds == 0) {
      await _search();
    } else {
      if (!_submitted) _scheduleSuggestions();
      notifyListeners();
    }
  }

  Future<void> loadMore() async {
    if (_disposed ||
        _isLoading ||
        _isLoadingMore ||
        _nextPage == null ||
        _retryAfterSeconds > 0) {
      return;
    }
    await _search(page: _nextPage!, append: true);
  }

  Future<void> _search({int page = 1, bool append = false}) async {
    final request = _searchRequest = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        !_disposed &&
        identical(request, _searchRequest) &&
        (scope == null || session!.isCurrent(scope));
    _isLoading = !append;
    _isLoadingMore = append;
    _error = null;
    _loadMoreError = null;
    notifyListeners();
    try {
      final result = await _service.search(
        query: _query,
        type: _type,
        node: _node,
        page: page,
        scope: scope,
        cancelToken: request,
      );
      if (!isCurrent()) return;
      _groups = append ? _merge(_groups, result.groups) : result.groups;
      _nextPage = result.nextPage;
    } on Exception catch (error) {
      if (!isCurrent()) return;
      if (append) {
        _loadMoreError = error;
      } else {
        _error = error;
      }
      _applyCooldown(error);
    } finally {
      if (isCurrent()) {
        _searchRequest = null;
        _isLoading = false;
        _isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  void _scheduleSuggestions() {
    if (_query.isEmpty || _retryAfterSeconds > 0) return;
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _debounce = null;
      unawaited(_suggest());
    });
  }

  Future<void> _suggest() async {
    final request = _suggestRequest = CancelToken();
    final session = _service.session;
    final scope = session?.scope;
    bool isCurrent() =>
        !_disposed &&
        identical(request, _suggestRequest) &&
        (scope == null || session!.isCurrent(scope));
    _isSuggesting = true;
    notifyListeners();
    try {
      final result = await _service.suggest(
        query: _query,
        node: _node,
        scope: scope,
        cancelToken: request,
      );
      if (isCurrent()) _suggestions = result;
    } on Exception catch (error) {
      // 建议错误不进入搜索错误态；限流时间同时约束两种请求。
      if (isCurrent()) _applyCooldown(error);
    } finally {
      if (isCurrent()) {
        _suggestRequest = null;
        _isSuggesting = false;
        notifyListeners();
      }
    }
  }

  void _applyCooldown(Exception error) {
    if (error is! NodeLocApiException || error.statusCode != 429) return;
    final seconds = ((error.retryAfter?.inMilliseconds ?? 1000) / 1000).ceil();
    if (seconds <= _retryAfterSeconds) return;
    _retryAfterSeconds = seconds;
    _cooldown?.cancel();
    _cooldown = Timer.periodic(const Duration(seconds: 1), (timer) {
      _retryAfterSeconds--;
      if (_retryAfterSeconds == 0) {
        timer.cancel();
        _cooldown = null;
      }
      notifyListeners();
    });
  }

  void _onSessionChanged() {
    final wasSubmitted = _submitted;
    _cooldown?.cancel();
    _cooldown = null;
    _retryAfterSeconds = 0;
    _reset();
    _submitted = wasSubmitted;
    if (_submitted) {
      unawaited(_search());
    } else {
      _scheduleSuggestions();
      notifyListeners();
    }
  }

  void _reset() {
    _debounce?.cancel();
    _debounce = null;
    _searchRequest?.cancel();
    _searchRequest = null;
    _suggestRequest?.cancel();
    _suggestRequest = null;
    _identity = Object();
    _groups = const {};
    _suggestions = null;
    _nextPage = null;
    _submitted = false;
    _isLoading = false;
    _isLoadingMore = false;
    _isSuggesting = false;
    _error = null;
    _loadMoreError = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _service.session?.removeListener(_onSessionChanged);
    _reset();
    _cooldown?.cancel();
    super.dispose();
  }

  static String? _slug(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  static Map<NodeLocSearchType, List<NodeLocSearchHit>> _merge(
    Map<NodeLocSearchType, List<NodeLocSearchHit>> previous,
    Map<NodeLocSearchType, List<NodeLocSearchHit>> next,
  ) => Map.unmodifiable({
    for (final category in {...previous.keys, ...next.keys})
      category: List<NodeLocSearchHit>.unmodifiable(
        {
          for (final hit in [...?previous[category], ...?next[category]])
            hit.key: hit,
        }.values,
      ),
  });
}

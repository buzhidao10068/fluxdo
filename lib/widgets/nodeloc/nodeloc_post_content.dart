import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fluxdo_render/fluxdo_render.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/nodeloc_video.dart';
import '../../services/nodeloc/nodeloc_images.dart';
import '../../services/nodeloc/nodeloc_site_config.dart';
import '../../services/nodeloc/nodeloc_videos_service.dart';

/// 正文资源使用网站 origin，与 API 路径和旧站资源解析保持独立。
Uri? resolveNodeLocContentUrl(NodeLocSiteConfig site, String reference) {
  if (reference.trim().isEmpty) return null;
  try {
    final uri = site.resolveResource(reference.trim());
    if ((uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty) {
      return uri;
    }
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  return null;
}

/// 将服务端 HTML 适配到通用渲染器，主动内容丢弃，未知展示标签由渲染器降级。
String prepareNodeLocHtml(String source, NodeLocSiteConfig site) {
  final fragment = html.parseFragment(source);
  // 网页图片按钮依赖站点 JS，先保留内容图并接入渲染器的原图链接契约。
  for (final button in fragment.querySelectorAll(
    'figure.pic button.pic-open',
  )) {
    final content = dom.Element.tag('span');
    for (final image in button.querySelectorAll('img')) {
      final original = resolveNodeLocContentUrl(
        site,
        image.attributes['data-full'] ?? '',
      );
      if (original == null) {
        content.nodes.add(image);
      } else {
        final anchor = dom.Element.tag('a')
          ..classes.add('lightbox')
          ..attributes['href'] = original.toString();
        anchor.nodes.add(image);
        content.nodes.add(anchor);
      }
    }
    button.replaceWith(content);
  }
  // NodeLoc 视频占位节点沿用通用渲染器的懒加载视频卡片及外部打开行为。
  for (final video in fragment.querySelectorAll('div.video-embed')) {
    video.classes.add('lazy-video-container');
    video.attributes['data-provider-name'] =
        video.attributes['data-provider'] ?? '';
  }
  for (final element in fragment.querySelectorAll(
    'script, style, template, object, embed, base, link, meta, form, input, button',
  )) {
    element.remove();
  }
  for (final element in fragment.querySelectorAll('*')) {
    final trackedHref = element.attributes['data-href'];
    if (trackedHref != null) {
      element.attributes['href'] = trackedHref;
    }
    for (final attribute in element.attributes.keys.toList()) {
      final name = attribute.toString().toLowerCase();
      if (name.startsWith('on') || name == 'srcdoc' || name == 'srcset') {
        element.attributes.remove(attribute);
      } else if (name == 'href' ||
          name == 'src' ||
          name == 'poster' ||
          name == 'data-src' ||
          name == 'data-orig-src' ||
          name == 'data-orig-href' ||
          name == 'data-href' ||
          name == 'data-video-src' ||
          name == 'data-thumbnail-src' ||
          name == 'data-onebox-src') {
        final uri = resolveNodeLocContentUrl(
          site,
          element.attributes[attribute]!,
        );
        if (uri == null) {
          element.attributes.remove(attribute);
        } else {
          element.attributes[attribute] = uri.toString();
        }
      } else if (name == 'width' || name == 'height') {
        final dimension = double.tryParse(element.attributes[attribute]!);
        if (dimension == null || !dimension.isFinite || dimension <= 0) {
          element.attributes.remove(attribute);
        }
      }
    }
  }
  return fragment.outerHtml;
}

class NodeLocPostContent extends StatefulWidget {
  const NodeLocPostContent({
    super.key,
    required this.html,
    required this.site,
    required this.images,
    this.videos,
    this.pollBuilder,
  });

  final String html;
  final NodeLocSiteConfig site;
  final NodeLocImages images;
  final NodeLocVideosService? videos;
  final PollBuilder? pollBuilder;

  @override
  State<NodeLocPostContent> createState() => _NodeLocPostContentState();
}

class _NodeLocPostContentState extends State<NodeLocPostContent> {
  late String _html;
  List<BlockNode>? _nodes;
  String? _fallback;
  final _uploadIds = <String, String>{};
  CancelToken? _videoRequest;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant NodeLocPostContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.html != oldWidget.html ||
        widget.site != oldWidget.site ||
        widget.videos != oldWidget.videos) {
      _prepare();
    }
  }

  void _prepare() {
    _videoRequest?.cancel();
    _videoRequest = null;
    _uploadIds.clear();
    _fallback = null;
    _nodes = null;
    final fragment = html.parseFragment(widget.html);
    for (final poll in fragment.querySelectorAll('div.poll[data-poll]')) {
      poll.attributes['data-poll-name'] = poll.attributes['data-poll']!;
    }
    for (final video in fragment.querySelectorAll(
      'div.video-embed[data-provider="upload"]',
    )) {
      final legacy = resolveNodeLocContentUrl(
        widget.site,
        video.attributes['data-src'] ?? '',
      );
      final id = video.attributes['data-video-id'] ?? '';
      final service = widget.videos;
      String? reference = legacy?.toString();
      if (reference == null &&
          service != null &&
          NodeLocVideo.isValidSha1(id)) {
        reference = service.endpoint(id).toString();
        _uploadIds[reference] = id;
      }
      if (reference != null) {
        video.querySelectorAll('a').forEach((anchor) => anchor.remove());
        video.nodes.add(dom.Element.tag('a')..attributes['href'] = reference);
      }
    }
    _html = prepareNodeLocHtml(fragment.outerHtml, widget.site);
    try {
      _nodes = ParagraphParser().parse(_html);
    } catch (_) {
      // 解析失败仍只显示清理后的文字，禁止把 HTML 源码直接交给 Text。
      _fallback = html.parseFragment(_html).text ?? '';
    }
  }

  void _open(BuildContext context, String reference) {
    final id = _uploadIds[reference];
    if (id != null) {
      unawaited(_openUpload(id));
      return;
    }
    final uri = resolveNodeLocContentUrl(widget.site, reference);
    if (uri != null) unawaited(_launch(uri));
  }

  Future<void> _openUpload(String id) async {
    final service = widget.videos;
    if (service == null || _videoRequest != null) return;
    final request = CancelToken();
    _videoRequest = request;
    final scope = service.session?.scope;
    try {
      final video = await service.detail(
        id,
        scope: scope,
        cancelToken: request,
      );
      if (!mounted || request.isCancelled || widget.videos != service) return;
      if (scope != null && !service.session!.isCurrent(scope)) return;
      final uri = service.playbackUri(video);
      if (uri != null) await _launch(uri);
    } catch (_) {
      // 请求失败或视频尚未就绪时保留卡片，下一次点击重新查询。
    } finally {
      if (identical(_videoRequest, request)) _videoRequest = null;
    }
  }

  @override
  void dispose() {
    _videoRequest?.cancel();
    super.dispose();
  }

  Future<void> _launch(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // 平台无可用处理器时保留正文，链接失败不影响阅读和滚动。
    }
  }

  Widget _image(BuildContext context, ImageRun image, int total) {
    Widget placeholder() => defaultImageContentBuilder(
      context,
      ImageRun(src: '', width: image.width, height: image.height),
      total,
    );
    if (resolveNodeLocContentUrl(widget.site, image.src) == null) {
      return placeholder();
    }
    return ContentTapTarget(
      onTap:
          ImageLinkScope.maybeOf(context) ??
          () => _open(context, image.lightboxUrl ?? image.src),
      child: Image(
        image: widget.images.provider(image.src),
        width: image.width,
        height: image.height,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => placeholder(),
      ),
    );
  }

  Widget _emoji(BuildContext context, EmojiRun emoji, double size) {
    Widget placeholder() => defaultEmojiImageBuilder(
      context,
      EmojiRun(url: '', name: emoji.name),
      size,
    );
    if (resolveNodeLocContentUrl(widget.site, emoji.url) == null) {
      return placeholder();
    }
    return Image(
      image: widget.images.provider(emoji.url),
      width: size,
      height: size,
      errorBuilder: (_, _, _) => placeholder(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_fallback != null) return Text(_fallback!);
    return FluxdoRender(
      cookedHtml: _html,
      parsedNodes: _nodes,
      selectionEnabled: false,
      linkHandler: _open,
      pollBuilder: widget.pollBuilder,
      imageContentBuilder: _image,
      emojiImageBuilder: _emoji,
    );
  }
}

import 'dart:async';
import 'dart:io';

import 'package:catcher_2/catcher_2.dart';
import 'package:chinese_font_library/chinese_font_library.dart';
import 'package:common_ui/common_ui.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as acrylic;
import 'package:flutter_displaymode/flutter_displaymode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fluxdo_render/fluxdo_render.dart'
    show FlattenCache, FluxdoRenderShapes, ParagraphLayoutCache;
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:native_animated_image/native_animated_image.dart'
    show NativeAnimatedImageProvider;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_media_kit/video_player_media_kit.dart';
import 'package:window_manager/legacy.dart';

import 'l10n/s.dart';
import 'modules/mini_apps/mini_app_window_app.dart';
import 'pages/nodeloc_topics_page.dart';
import 'providers/locale_provider.dart';
import 'providers/preferences_provider.dart';
import 'providers/theme_provider.dart';
import 'services/audio/just_audio_gst.dart';
import 'services/blob_image_cache.dart';
import 'services/fonts/font_catalog.dart';
import 'services/fonts/font_download_service.dart';
import 'services/launch_splash_handoff.dart';
import 'services/local_notification_service.dart' show navigatorKey;
import 'services/log/filtered_catcher_logger.dart';
import 'services/log/json_file_handler.dart';
import 'services/log/log_writer.dart';
import 'services/migration_service.dart';
import 'services/navigation/app_route_observer.dart';
import 'services/navigation/keyboard_focus_guard.dart';
import 'services/nodeloc/nodeloc_api_transport.dart';
import 'services/nodeloc/nodeloc_auth_controller.dart';
import 'services/nodeloc/nodeloc_account_cache.dart';
import 'services/nodeloc/nodeloc_session.dart';
import 'services/nodeloc/nodeloc_site_config.dart';
import 'services/storage/system_secret_store.dart';
import 'widgets/auth/nodeloc_auth_scope.dart';
import 'services/window_state_service.dart';
import 'theme/app_background.dart';
import 'theme/app_theme.dart';
import 'theme/festival_calendar.dart';
import 'theme/shape_presets.dart';
import 'theme/theme_registry.dart';
import 'theme/theme_resolver.dart';
import 'utils/frame_jank_monitor.dart';
import 'utils/image_decode_gate.dart';
import 'utils/platform_utils.dart';
import 'utils/time_utils.dart';
import 'widgets/common/app_background_layer.dart';
import 'widgets/common/app_glass_settings.dart';
import 'widgets/common/paper_texture.dart';
import 'widgets/esc_fallback_observer.dart';
import 'widgets/festival/festival_decor.dart';
import 'widgets/festival/festival_pattern.dart';
import 'widgets/post/post_item/render_parse_cache.dart';

export 'services/background/ios_background_fetch.dart' show callbackDispatcher;

// 兼容升级前的 Android 文档任务，不再启动微应用宿主。
@pragma('vm:entry-point')
Future<void> androidMiniAppWindowMain() async {}

/// 应用 Android 屏幕刷新率偏好。
/// 偏好值 0 表示跟随系统（auto），非 0 则按目标刷新率从 supported 中选最匹配的 mode。
/// 失败不阻塞启动。
Future<void> _applyAndroidDisplayMode(SharedPreferences prefs) async {
  final targetRate = prefs.getInt('pref_display_mode_refresh_rate') ?? 0;
  try {
    if (targetRate == 0) {
      await FlutterDisplayMode.setPreferredMode(DisplayMode.auto);
      return;
    }
    final modes = await FlutterDisplayMode.supported;
    final active = await FlutterDisplayMode.active;
    // 优先选分辨率匹配 active 的相同刷新率 mode；否则退化为任意分辨率
    final matches = modes
        .where((m) => m.refreshRate.round() == targetRate)
        .toList();
    if (matches.isEmpty) {
      await FlutterDisplayMode.setPreferredMode(DisplayMode.auto);
      return;
    }
    final picked = matches.firstWhere(
      (m) => m.width == active.width && m.height == active.height,
      orElse: () => matches.first,
    );
    await FlutterDisplayMode.setPreferredMode(picked);
  } catch (e) {
    debugPrint('[Main] 应用屏幕刷新率失败: $e');
  }
}

Future<void> main() async {
  // 旧协议升级实体机侧装测试使用独立数据目录，避免碰触日常 FluxDO 的
  // Documents\logs 与系统临时目录。此开关仅用于测试构建。
  const protocolUpgradeValidation = bool.fromEnvironment(
    'FLUXLOC_PROTOCOL_UPGRADE_VALIDATION',
  );
  FluxdoWidgetsBinding.ensureInitialized();
  if (await closeLegacyDesktopMiniAppWindow()) return;
  if (Platform.isAndroid) {
    // 原生启动屏需与首帧交接；Android 微应用历史入口由原生 Activity 单独分流。
    await LaunchSplashHandoff.init();
  }

  // 桌面媒体后端只注册播放器实现，不加载社区数据。
  if (Platform.isLinux) {
    JustAudioGst.registerWith();
  } else {
    JustAudioMediaKit.ensureInitialized(linux: false);
  }
  if (Platform.isWindows || Platform.isLinux) {
    VideoPlayerMediaKit.ensureInitialized(windows: true, linux: true);
  }
  NativeAnimatedImageProvider.firstFrameGate = ImageDecodeGate.run;
  FlattenCache.profileHook = (micros) =>
      FrameJankMonitor.noteSpan('flat:miss', micros);
  ParagraphLayoutCache.profileHook = (micros) =>
      FrameJankMonitor.noteSpan('tlay:miss', micros);

  // 掉帧监控:debug/profile 无条件启用;release 由"性能诊断"设置开关
  // 控制(见下方 prefs 读取处)。Logcat 过滤 "JANK",或在设置 → 性能诊断
  // 页内直接查看与导出。不要用开着 DevTools Performance 页的体感判断
  // 卡顿(观察者效应)。
  if (!kReleaseMode) {
    FrameJankMonitor.start();
  }

  // Widget 级 build profiling 会为每次 build 写 Timeline 事件,对多楼层
  // 首建场景有明显观察者效应。默认关闭;需要深度归因时通过
  // --dart-define=FLUXDO_PROFILE_WIDGET_BUILDS=true 临时开启。
  const profileWidgetBuilds = bool.fromEnvironment(
    'FLUXDO_PROFILE_WIDGET_BUILDS',
  );
  if (!kReleaseMode && profileWidgetBuilds) {
    debugProfileBuildsEnabled = true;
  }

  // Release 模式下禁用 debugPrint 输出：全项目有数百处 debugPrint 调试输出，
  // 它们在 release 下默认仍会写 logcat/console，徒增 I/O 开销。
  // 需要持久化的日志统一走 AppLogger（落盘到统一 JSONL）。
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // Flutter ImageCache 默认 100 MB / 1000 项。两个上限任一超过就 LRU evict。
  //
  // sticker / emoji 场景非常吃缓存:用户订阅 10+ 个表情包 group(每 group
  // 100-300 张)+ Discourse 自带几千个 emoji + 头像 + 贴内图,加起来很容易
  // 超过 5000 项,触发 LRU evict 后滚回去就要重新解码,用户感知卡顿。
  //
  // 256 MB / 30000 项:emoji thumbnail(64px)~16 KB、sticker thumbnail
  // (160px)~100 KB,256 MB 足够装下"全部 emoji + 几个 sticker group +
  // 当前贴图"。之前调过 800 MB,但中端 Android 机上内存压力换来系统级
  // GC / LMK 卡顿,得不偿失 —— 磁盘 PNG 缩略图缓存命中本来就是毫秒级,
  // evict 的重解成本远比内存压力的代价低。
  PaintingBinding.instance.imageCache.maximumSizeBytes = 256 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 30000;

  // 启用 Edge-to-Edge 模式（小白条沉浸式）
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // 固定使用 NodeLoc。启动只准备本地外壳，社区请求由页面按需发起。
  final prefsFuture = SharedPreferences.getInstance();
  final futures = <Future<void>>[prefsFuture, TimeUtils.initialize()];
  if (!protocolUpgradeValidation) {
    futures.add(LogWriter.init());
    futures.add(ThemeRegistry.loadBuiltins());
    futures.add(FontCatalog.load());
    futures.add(FestivalCalendar.load());
  }
  // 桌面平台初始化 window_manager 和 flutter_acrylic
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    futures.add(windowManager.ensureInitialized());
    futures.add(acrylic.Window.initialize());
  }
  await Future.wait(futures);
  final prefs = await prefsFuture;
  if (!protocolUpgradeValidation) {
    // 已下载字体：扫描安装目录，并在首帧前注册已选字体，避免先闪系统字体
    await FontDownloadService.instance.initialize(prefs);
    await ThemeNotifier.preloadFonts(prefs);
  }

  // 只清理已进入临时回收区的目录和过期图片缓存，不执行旧站 Cookie 迁移。
  // 侧装协议验证期间禁用系统临时目录清理，避免影响同账户的正式客户端。
  if (!protocolUpgradeValidation) {
    unawaited(() async {
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      await Future<void>.delayed(const Duration(seconds: 60));
      await MigrationService.purgeTrash();
      await BlobImageCache.sweep(prefs);
    }());
  }

  // release 下按设置开关启用性能监控(debug/profile 已在上方无条件启用)
  if (kReleaseMode && (prefs.getBool(FrameJankMonitor.prefKey) ?? false)) {
    FrameJankMonitor.start();
  }

  // 桌面平台：三端 runner 均隐藏启动（macOS 在 MainFlutterWindow 首次
  // order 时隐藏，Windows/Linux 由 runner 创建隐藏窗口），正常冷启动都
  // 走下方 else 分支：首帧光栅化后恢复窗口状态再显示，避免默认位置闪烁。
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    await acrylic.Window.setEffect(
      effect: Platform.isMacOS
          ? acrylic.WindowEffect.sidebar
          : Platform.isWindows
          ? acrylic.WindowEffect.mica
          : acrylic.WindowEffect.disabled,
    );
    final isVisible = await windowManager.isVisible();
    await windowManager.setPreventClose(true);
    // 首屏尚未挂载时也能保存和关闭窗口。
    WindowStateService.instance.startListening();
    if (isVisible) {
      // 窗口已可见（热重启，或原生隐藏启动未生效的兜底路径）：
      // macOS 走 restore() 读取并应用保存的窗口状态——attach() 只刷新
      // 最大化缓存不读状态文件，曾导致 macOS 冷启动永远回到 XIB 默认
      // 位置；Windows/Linux 可见说明状态已恢复过，attach 即可。
      if (Platform.isMacOS) {
        await WindowStateService.instance.restore(prefs);
      } else {
        await WindowStateService.instance.attach(prefs);
      }
      if (Platform.isLinux) {
        await windowManager.focus();
      }
    } else {
      // 冷启动：窗口保持隐藏，推迟到 Flutter 首帧光栅化后再恢复位置并显示，
      // 避免应用外壳尚未绘制时露出空白窗口。
      // Future.any 兜底：极端情况下首帧迟迟未到时也要把窗口显示出来。
      unawaited(() async {
        await Future.any([
          WidgetsBinding.instance.waitUntilFirstFrameRasterized,
          Future.delayed(const Duration(seconds: 3)),
        ]);
        await windowManager.waitUntilReadyToShow(null, () async {
          await WindowStateService.instance.restore(prefs);
          if (Platform.isLinux) {
            await windowManager.focus();
          }
        });
      }());
    }
  }

  // 应用竖屏锁定设置（仅移动端）
  if (Platform.isIOS || Platform.isAndroid) {
    final portraitLock = prefs.getBool('pref_portrait_lock') ?? false;
    if (portraitLock) {
      PreferencesNotifier.isPortraitLocked = true;
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
    }
  }

  // 应用 Android 屏幕刷新率偏好（不阻塞启动）
  if (Platform.isAndroid) {
    unawaited(_applyAndroidDisplayMode(prefs));
  }

  // 记录应用启动日志
  LogWriter.instance.write({
    'timestamp': DateTime.now().toIso8601String(),
    'level': 'info',
    'type': 'lifecycle',
    'event': 'app_start',
    'message': '应用启动',
  });

  final savedLocale = prefs.getString('pref_locale');
  if (savedLocale != null && savedLocale != 'system') {
    await LocaleSettings.setLocaleRaw(savedLocale);
  } else {
    await LocaleSettings.useDeviceLocale();
  }

  // 过滤 Flutter 框架已知 bug（https://github.com/flutter/flutter/issues/115787）
  // SelectionArea + CustomScrollView 拖选时触发的断言错误，仅 debug 模式出现
  bool filterKnownFrameworkBugs(Report report) {
    final error = report.error;
    if (error is AssertionError &&
        error.message?.toString().contains(
              'Drag target size is larger than scrollable size',
            ) ==
            true) {
      return false;
    }
    return true;
  }

  // 配置 Catcher2 全局异常捕获
  final debugConfig = Catcher2Options(
    SilentReportMode(),
    [ConsoleHandler(), JsonFileHandler()],
    handlerTimeout: 10000,
    filterFunction: filterKnownFrameworkBugs,
    logger: FilteredCatcherLogger(),
  );
  final releaseConfig = Catcher2Options(
    SilentReportMode(),
    [JsonFileHandler()],
    handlerTimeout: 10000,
    filterFunction: filterKnownFrameworkBugs,
    logger: FilteredCatcherLogger(),
  );

  Catcher2(
    navigatorKey: navigatorKey,
    rootWidget: ProviderScope(
      // 禁用 Riverpod 默认的指数退避，目录请求失败后由用户选择重试。
      retry: (_, _) => null,
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      child: const MainApp(),
    ),
    debugConfig: debugConfig,
    releaseConfig: releaseConfig,
    profileConfig: releaseConfig,
    enableLogger: kDebugMode,
  );
}

/// 只给 textTheme/primaryTextTheme 注入中文 fallback，保留 ThemeData 原本的
/// fontFamily 与 weight 配置（避免覆盖 Android OEM 字体导致视觉变粗）。
///
/// 已有 fallback 的样式（主题的宋体 / 等宽标题）保留原链，系统中文字体接在后面。
ThemeData _withChineseFallback(ThemeData base) {
  final fallback = SystemChineseFont.fontFamilyFallback;
  TextStyle? merge(TextStyle? style) => style?.copyWith(
    fontFamilyFallback: [...?style.fontFamilyFallback, ...fallback],
  );
  TextTheme apply(TextTheme t) => t.copyWith(
    displayLarge: merge(t.displayLarge),
    displayMedium: merge(t.displayMedium),
    displaySmall: merge(t.displaySmall),
    headlineLarge: merge(t.headlineLarge),
    headlineMedium: merge(t.headlineMedium),
    headlineSmall: merge(t.headlineSmall),
    titleLarge: merge(t.titleLarge),
    titleMedium: merge(t.titleMedium),
    titleSmall: merge(t.titleSmall),
    bodyLarge: merge(t.bodyLarge),
    bodyMedium: merge(t.bodyMedium),
    bodySmall: merge(t.bodySmall),
    labelLarge: merge(t.labelLarge),
    labelMedium: merge(t.labelMedium),
    labelSmall: merge(t.labelSmall),
  );
  return base.copyWith(
    textTheme: apply(base.textTheme),
    primaryTextTheme: apply(base.primaryTextTheme),
  );
}

/// 页面背景构建器需保持同一实例：[PageBackgroundScope] 按引用比较，
/// 换实例会通知所有路由重建背景（顶层函数的引用恒定）。
Widget _paperBackgroundBuilder(BuildContext context) => PaperBackground(
  color: Theme.of(context).colorScheme.surface.withValues(alpha: 1),
);

final Map<FestivalPatternKind, WidgetBuilder> _festivalBackgrounds = {};

WidgetBuilder _festivalBackgroundBuilder(FestivalPatternKind kind) =>
    _festivalBackgrounds[kind] ??= (context) {
      final scheme = Theme.of(context).colorScheme;
      return FestivalPatternBackground(
        kind: kind,
        color: scheme.surface.withValues(alpha: 1),
        ink: festivalPatternInk(scheme),
      );
    };

(AppBackground, WidgetBuilder)? _userBackground;

WidgetBuilder _userBackgroundBuilder(AppBackground background) {
  final cached = _userBackground;
  if (cached != null && identical(cached.$1, background)) return cached.$2;
  Widget builder(BuildContext _) => AppBackgroundLayer(background: background);
  _userBackground = (background, builder);
  return builder;
}

final _routeInteractionObserver = RouteInteractionObserver();

class MainApp extends ConsumerStatefulWidget {
  const MainApp({super.key, this.createTransport});

  final NodeLocApiTransport Function(String acceptLanguage)? createTransport;

  @override
  ConsumerState<MainApp> createState() => _MainAppState();
}

class _MainAppState extends ConsumerState<MainApp> with WidgetsBindingObserver {
  NodeLocAuthController? _auth;
  NodeLocSession? _session;

  NodeLocApiTransport _createTransport(String language) =>
      widget.createTransport?.call(language) ??
      NodeLocApiTransport(
        acceptLanguage: language,
        session: _session!,
        onUnauthorized: (scope) => unawaited(_auth!.expire(scope)),
      );

  @override
  void initState() {
    super.initState();
    if (widget.createTransport == null) {
      final session = _session = NodeLocSession(NodeLocSiteConfig.production);
      _auth = NodeLocAuthController(
        session: session,
        store: SystemSecretStore.instance,
        createTransport: (session, language) => NodeLocApiTransport(
          session: session,
          acceptLanguage: language,
        ),
        clearCache: NodeLocAccountCache(session).clearScope,
      );
      unawaited(
        _auth!.restore(
          WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag(),
        ),
      );
    }
    // 在 MaterialApp 之前注册，拦住仍由历史平台配置送达的外部导航。
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(themeProvider.notifier).startFestivalClock();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _auth?.dispose();
    _session?.dispose();
    super.dispose();
  }

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async => true;

  @override
  void didHaveMemoryPressure() {
    RenderParseCache.clear();
    FlattenCache.evictAll();
    unawaited(FrameJankMonitor.persistSnapshot());
  }

  Route<void> _homeRoute() => InteractionPageRoute<void>(
    settings: const RouteSettings(name: Navigator.defaultRouteName),
    builder: (_) => NodeLocTopicsPage(createTransport: _createTransport),
  );

  @override
  Widget build(BuildContext context) {
    final themeState = ref.watch(themeProvider);
    final fullscreenSwipeBack = ref.watch(
      preferencesProvider.select((p) => p.fullscreenSwipeBack),
    );
    ref.listen<Locale?>(localeProvider, (_, next) {
      unawaited(_syncSlangLocale(next));
    });

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        // 把系统动态色原始 primary 存到 ThemeState 中；
        // 明暗两套齐全才采用，缺一侧回退种子色（沿用原逻辑）
        final rawDynamicPrimary = lightDynamic != null && darkDynamic != null
            ? lightDynamic.primary
            : null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ref
                .read(themeProvider.notifier)
                .setDynamicPrimary(rawDynamicPrimary);
          }
        });

        // 主题与纯黑/透明修饰由 ThemeResolver 合成（Material 主题默认走
        // 完整 fromSeed，表面带种子色相）。
        // 动态色路径只取系统动态色 primary 当种子，不用 OEM 原始 scheme。
        // 配色取生效主题（节日期间为节日配色），圆角与字体仍跟随用户主题
        final colorSpec = themeState.effectiveColorSpec;
        final resolvedTheme = ThemeResolver.resolve(
          spec: colorSpec,
          accentId: themeState.accentFor(colorSpec),
          mode: themeState.mode,
          black: themeState.blackEnabled,
          seed: themeState.effectiveSeedColor,
          variant: themeState.schemeVariant,
        );
        // 形状 token：注入 ThemeData，并同步给拿不到 context 的绘制代码
        final shapes = themeState.effectiveShapes;
        UiShapes.current = shapes;
        FluxdoRenderShapes.current = shapes.render;
        final lightScheme = resolvedTheme.light;
        final darkScheme = resolvedTheme.dark;

        return TranslationProvider(
          child: Builder(
            builder: (context) => MaterialApp(
              scrollBehavior: const DesktopScrollInteractionBehavior(),
              navigatorKey: navigatorKey,
              navigatorObservers: [
                _routeInteractionObserver,
                appRouteObserver,
                keyboardFocusGuard,
                JankNavObserver(),
                EscFallbackObserver(),
              ],
              title: context.l10n.category_nodeLocTitle,
              // 固定站点模式忽略外部社区链接，只创建话题首页路由。
              onGenerateInitialRoutes: (_) => [_homeRoute()],
              onGenerateRoute: (settings) =>
                  settings.name == Navigator.defaultRouteName
                  ? _homeRoute()
                  : null,
              locale: TranslationProvider.of(context).flutterLocale,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              supportedLocales: AppLocaleUtils.supportedLocales,
              themeMode: resolvedTheme.mode,
              // 仅注入 fontFamilyFallback，不替换 textTheme，避免覆盖 Android OEM
              // 系统字体（chinese_font_library 自带的 ThemeData.useSystemChineseFont
              // 会强制改为 Roboto，导致字体显得比之前粗）。
              theme: _withChineseFallback(
                buildAppTheme(
                  lightScheme,
                  resolvedTheme.lightColors,
                  shapes,
                  themeState,
                  fullscreenSwipeBack: fullscreenSwipeBack,
                  pageBackground: themeState.hasPageBackground,
                  style: themeState.effectiveStyle,
                ),
              ),
              darkTheme: _withChineseFallback(
                buildAppTheme(
                  darkScheme,
                  resolvedTheme.darkColors,
                  shapes,
                  themeState,
                  fullscreenSwipeBack: fullscreenSwipeBack,
                  pageBackground: themeState.hasPageBackground,
                  style: themeState.effectiveStyle,
                ),
              ),
              builder: (context, child) {
                final brightness = Theme.of(context).brightness;
                // 页面背景：用户背景图优先，其次是节日底纹、主题的纸张纹理
                final WidgetBuilder? pageBackground =
                    themeState.isTransparentActive
                    ? _userBackgroundBuilder(themeState.background)
                    : themeState.isFestivalPatternActive
                    ? _festivalBackgroundBuilder(
                        FestivalPatternKind.forFestival(
                          themeState.activeFestival!.festival.id,
                        ),
                      )
                    : themeState.isPaperTextureActive
                    ? _paperBackgroundBuilder
                    : null;
                final iconBrightness = brightness == Brightness.light
                    ? Brightness.dark
                    : Brightness.light;
                // 桌面平台：跟随应用主题明暗切换窗口效果
                if (PlatformUtils.isDesktop) {
                  final isDark = brightness == Brightness.dark;
                  acrylic.Window.setEffect(
                    // 有页面背景（自定义背景、主题纹理）时禁用系统窗口
                    // 效果，避免桌面壁纸与页面背景叠在一起
                    effect: themeState.hasPageBackground
                        ? acrylic.WindowEffect.disabled
                        : Platform.isMacOS
                        ? acrylic.WindowEffect.sidebar
                        : Platform.isWindows
                        ? acrylic.WindowEffect.mica
                        : acrylic.WindowEffect.disabled,
                    dark: isDark,
                  );
                  if (Platform.isMacOS) {
                    acrylic.Window.overrideMacOSBrightness(dark: isDark);
                  }
                }
                final auth = _auth;
                if (auth != null) {
                  child = NodeLocAuthScope(
                    controller: auth,
                    child: child ?? const SizedBox.shrink(),
                  );
                }
                Widget result = AnnotatedRegion<SystemUiOverlayStyle>(
                  value: SystemUiOverlayStyle(
                    statusBarColor: Colors.transparent,
                    statusBarIconBrightness: iconBrightness,
                    systemNavigationBarIconBrightness: iconBrightness,
                    systemNavigationBarColor: Colors.transparent,
                    // Android 28 上 dividerColor 不能完全透明，用 withAlpha(1) 兼容
                    systemNavigationBarDividerColor: Colors.transparent
                        .withAlpha(1),
                    // 关闭系统自动 scrim，实现完全沉浸
                    systemNavigationBarContrastEnforced: false,
                  ),
                  child: Stack(
                    fit: StackFit.passthrough,
                    children: [
                      // 根背景兜底路由间隙，各页面独立铺背景。
                      if (pageBackground != null)
                        Positioned.fill(child: pageBackground(context)),
                      PageBackgroundScope(
                        backgroundBuilder: pageBackground,
                        child: UiDecor(
                          cornerBadge: themeState.isFestivalDecorActive
                              ? festivalCornerBadge
                              : null,
                          loadingIndicator: themeState.isFestivalDecorActive
                              ? festivalLoadingIndicator
                              : null,
                          child: child!,
                        ),
                      ),
                    ],
                  ),
                );

                result = Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (event) {
                    // 鼠标侧键返回（第 4 按钮，bit flag 0x08）。
                    if (PlatformUtils.isDesktop && event.buttons & 0x08 != 0) {
                      navigatorKey.currentState?.maybePop();
                    }
                  },
                  child: result,
                );

                // 修复小米 HyperOS 小窗(freeform)页面空白只剩底栏:
                // 引擎(API 35+)把 viewPaddingTop 抬到 WindowInsets captionBar
                // boundingRect.bottom(flutter/engine#54294),HyperOS 小窗上报的
                // rect 坐标系错误,padding.top 可达 600+(flutter/flutter#161086),
                // SafeArea/AppBar 内容被整体推出可视区。top padding 超过窗口
                // 高度 30% 必为异常值(真实状态栏 <100dp),钳回合理值。
                if (Platform.isAndroid) {
                  final mq = MediaQuery.of(context);
                  final threshold = mq.size.height * 0.3;
                  final padTop = mq.padding.top;
                  final viewTop = mq.viewPadding.top;
                  if (padTop > threshold || viewTop > threshold) {
                    result = MediaQuery(
                      data: mq.copyWith(
                        padding: mq.padding.copyWith(
                          top: padTop > threshold ? 20.0 : padTop,
                        ),
                        viewPadding: mq.viewPadding.copyWith(
                          top: viewTop > threshold ? 20.0 : viewTop,
                        ),
                      ),
                      child: result,
                    );
                  }
                }

                // 第三方组件迁移期间同步旧 Material 的主题和本地化。
                // ignore: deprecated_member_use
                return MaterialUiCompatibilityBridge(
                  child: AppGlassSettings(
                    // 玻璃的背景统一在这里每帧截取一次，包住导航与弹层
                    child: Builder(
                      builder: (context) => GlassCaptureHost(
                        enabled: GlassSettingsScope.of(context).allowsBlur(
                          highContrast: MediaQuery.highContrastOf(context),
                        ),
                        child: result,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

Future<void> _syncSlangLocale(Locale? locale) async {
  if (locale == null) {
    await LocaleSettings.useDeviceLocale();
    return;
  }

  final rawLocale = locale.countryCode?.isNotEmpty == true
      ? '${locale.languageCode}_${locale.countryCode}'
      : locale.languageCode;
  await LocaleSettings.setLocaleRaw(rawLocale);
}

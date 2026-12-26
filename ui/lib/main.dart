// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/bridge/demo_lyra_bridge.dart';
import 'core/bridge/lyra_bridge.dart';
import 'design_system/factory/lyra_design_system_scope.dart';
import 'design_system/factory/shadcn_factory.dart';
import 'design_system/tokens/lyra_tokens.dart';
import 'features/about/lyra_licenses.dart';
import 'features/services/core_music_service.dart';
import 'features/services/music_service.dart';
import 'features/settings/services/preferences_service.dart';
import 'features/shell/app_shell.dart';
import 'platform/linux_storage.dart';

/// Compile-time flag forcing demo backend mode (`--dart-define=LYRA_MOCK=true`).
const bool kForceMock = bool.fromEnvironment('LYRA_MOCK', defaultValue: false);

/// Determines whether the application should operate in read-only demo mode.
bool shouldUseMockMode({bool isWeb = kIsWeb, bool forceMock = kForceMock}) =>
    isWeb || forceMock;

/// Initializes [LyraBridge] before building the application shell.
Future<void> initializeLyraBridge({
  LyraBridge? bridge,
  bool? useMockMode,
  Future<String?> Function()? storageRootResolver,
}) async {
  final mockMode = useMockMode ?? shouldUseMockMode();

  if (mockMode) {
    final targetBridge = bridge ?? DemoLyraBridge();
    if (bridge == null) {
      LyraBridge.setInstance(targetBridge);
    }
    await targetBridge.initialize();
    debugPrint('[Lyra] LyraBridge initialized in demo mode');
    return;
  }

  final targetBridge = bridge ?? LyraBridge.instance;
  final resolver = storageRootResolver ?? resolveLyraStorageRoot;
  final storageRoot = await resolver();
  await targetBridge.initialize(storageRoot: storageRoot);
  debugPrint(
    '[Lyra] LyraBridge initialized '
    '(isMockMode=${targetBridge.isMockMode}, storageRoot=$storageRoot)',
  );
}

/// Result of initializing [PreferencesService] at application startup.
class PreferencesInitResult {
  final PreferencesService service;
  final String? recoveryBackupPath;
  final Object? error;

  const PreferencesInitResult({
    required this.service,
    this.recoveryBackupPath,
    this.error,
  });

  /// Whether initialization recovered from a corrupt preferences file by
  /// backing it up and creating a fresh persistent store.
  bool get recoveredFromCorruption => recoveryBackupPath != null;

  /// Whether initialization had to fall back to ephemeral in-memory storage.
  bool get isInMemoryFallback => service is InMemoryPreferencesService;
}

/// Initializes [PreferencesService] with corrupt-JSON recovery support.
///
/// On Linux, [configureLinuxSharedPreferences] installs an atomic preference
/// store that writes via `.tmp` -> `fsync` -> `rename` and backs up corrupt
/// JSON files to `.corrupt.<timestamp>`. If [getSharedPreferences] still
/// throws (for example, when a caller supplies an explicit recovery hook or
/// runs against a store with auto-recovery disabled), [recoverCorruptPreferences]
/// is invoked to back up the corrupt file and retry persistent initialization
/// before falling back to [InMemoryPreferencesService].
Future<PreferencesInitResult> initializePreferencesService({
  Future<SharedPreferences> Function()? getSharedPreferences,
  Future<String?> Function()? recoverCorruptPreferences,
  String? Function()? readRecoveryBackupPath,
}) async {
  final loader = getSharedPreferences ?? SharedPreferences.getInstance;
  try {
    final prefs = await loader();
    final backupPath = readRecoveryBackupPath?.call();
    if (backupPath != null && backupPath.isNotEmpty) {
      debugPrint(
        '[Lyra] WARNING: Recovered from corrupt preferences JSON. '
        'Corrupt file backed up to: $backupPath. '
        'Using fresh persistent SharedPreferencesService.',
      );
    } else {
      debugPrint(
        '[Lyra] PreferencesService initialized: SharedPreferencesService',
      );
    }
    return PreferencesInitResult(
      service: SharedPreferencesService(prefs),
      recoveryBackupPath: backupPath,
    );
  } catch (e, stack) {
    debugPrint('[Lyra] SharedPreferences initialization failed: $e\n$stack');

    if (recoverCorruptPreferences != null) {
      try {
        final backupPath = await recoverCorruptPreferences();
        if (backupPath != null && backupPath.isNotEmpty) {
          debugPrint(
            '[Lyra] WARNING: Backed up corrupt preferences file to: '
            '$backupPath. Retrying persistent SharedPreferences initialization...',
          );
          final recoveredPrefs = await loader();
          debugPrint(
            '[Lyra] PreferencesService recovered: SharedPreferencesService',
          );
          return PreferencesInitResult(
            service: SharedPreferencesService(recoveredPrefs),
            recoveryBackupPath: backupPath,
            error: e,
          );
        }
      } catch (recoveryError, recoveryStack) {
        debugPrint(
          '[Lyra] Corrupt preferences recovery failed: '
          '$recoveryError\n$recoveryStack',
        );
      }
    }

    debugPrint(
      '[Lyra] WARNING: Falling back to InMemoryPreferencesService; '
      'settings changes will not persist across restarts.',
    );
    return PreferencesInitResult(
      service: InMemoryPreferencesService(),
      error: e,
    );
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerLyraLicenses();
  if (kIsWeb) {
    BrowserContextMenu.disableContextMenu();
  }
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.linux) {
    PathProviderPlatform.instance = PathProviderLinux.private(
      applicationId: 'lyra',
    );
    configureLinuxSharedPreferences(PathProviderPlatform.instance);
    await migrateLinuxPreferences();
  }
  await initializeLyraBridge();
  final prefsInit = await initializePreferencesService();
  runApp(LyraApp(preferencesService: prefsInit.service));
}

/// Root application widget configuring Shadcn theme and Lyra Design System Scope.
class LyraApp extends StatefulWidget {
  final PreferencesService? preferencesService;
  final MusicService? musicService;

  const LyraApp({super.key, this.preferencesService, this.musicService});

  @override
  State<LyraApp> createState() => _LyraAppState();
}

/// Derives a [ShadColorScheme] based on the active [accentColor] and [brightness].
ShadColorScheme deriveShadColorScheme(
  String accentColor,
  Brightness brightness,
) {
  final isDark = brightness == Brightness.dark;
  final tokens = deriveLyraThemeTokens(accentColor, isDark);

  if (isDark) {
    const base = ShadZincColorScheme.dark(
      background: Color(0xFF101010),
      foreground: Color(0xFFEDEDED),
      card: Color(0xFF1B1B1B),
      cardForeground: Color(0xFFEDEDED),
      popover: Color(0xFF1B1B1B),
      popoverForeground: Color(0xFFEDEDED),
      border: Color(0xFF242424),
      input: Color(0xFF242424),
      secondary: Color(0xFF323232),
      secondaryForeground: Color(0xFFEDEDED),
      accent: Color(0xFF1C1C1C),
      accentForeground: Color(0xFFEDEDED),
      muted: Color(0xFF1C1C1C),
      mutedForeground: Color(0xFF8E8E8E),
    );

    return base.copyWith(
      primary: tokens.primary,
      primaryForeground: tokens.primaryForeground,
      ring: tokens.ring,
    );
  }

  const base = ShadZincColorScheme.light();
  return base.copyWith(
    primary: tokens.primary,
    primaryForeground: tokens.primaryForeground,
    ring: tokens.ring,
  );
}

class _LyraAppState extends State<LyraApp> {
  late final ValueNotifier<ThemeMode> _themeModeNotifier;
  String _currentAccentColor = 'zinc';
  LyraPerformanceConfig _currentPerformanceConfig =
      const LyraPerformanceConfig.high();
  late final MusicService _musicService;
  final ShadcnFactory _shadcnFactory = const ShadcnFactory();

  @override
  void initState() {
    super.initState();
    _musicService = widget.musicService ?? CoreMusicService();
    _currentAccentColor = widget.preferencesService?.accentColor ?? 'zinc';
    _currentPerformanceConfig =
        widget.preferencesService?.uiPerformanceConfig ??
        const LyraPerformanceConfig.high();
    _themeModeNotifier = ValueNotifier<ThemeMode>(
      widget.preferencesService?.themeMode ?? ThemeMode.dark,
    );
    _themeModeNotifier.addListener(_onThemeModeChanged);
    widget.preferencesService?.addListener(_onPreferencesChanged);
  }

  void _onPreferencesChanged() {
    if (mounted) {
      bool needRebuild = false;
      if (widget.preferencesService != null) {
        if (_themeModeNotifier.value != widget.preferencesService!.themeMode) {
          _themeModeNotifier.value = widget.preferencesService!.themeMode;
        }
        if (_currentAccentColor != widget.preferencesService!.accentColor) {
          _currentAccentColor = widget.preferencesService!.accentColor;
          needRebuild = true;
        }
        final nextPerf = widget.preferencesService!.uiPerformanceConfig;
        if (_currentPerformanceConfig != nextPerf) {
          _currentPerformanceConfig = nextPerf;
          needRebuild = true;
        }
      }
      if (needRebuild) {
        setState(() {});
      }
    }
  }

  void _onThemeModeChanged() {
    if (widget.preferencesService != null &&
        widget.preferencesService!.themeMode != _themeModeNotifier.value) {
      widget.preferencesService!.setThemeMode(_themeModeNotifier.value);
    }
  }

  @override
  void didUpdateWidget(covariant LyraApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.preferencesService != widget.preferencesService) {
      oldWidget.preferencesService?.removeListener(_onPreferencesChanged);
      widget.preferencesService?.addListener(_onPreferencesChanged);
      if (widget.preferencesService != null) {
        _themeModeNotifier.value = widget.preferencesService!.themeMode;
        _currentAccentColor = widget.preferencesService!.accentColor;
        _currentPerformanceConfig =
            widget.preferencesService!.uiPerformanceConfig;
      }
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.preferencesService?.removeListener(_onPreferencesChanged);
    _themeModeNotifier.removeListener(_onThemeModeChanged);
    _themeModeNotifier.dispose();
    super.dispose();
  }

  ShadThemeData _buildShadTheme({
    required bool isDark,
    required LyraThemeTokens tokens,
    required String accentColor,
    required LyraPerformanceConfig perf,
    required bool systemDisableAnimations,
  }) {
    final menuAnimDuration = perf.duration(
      const Duration(milliseconds: 100),
      systemDisableAnimations: systemDisableAnimations,
    );
    final menuReverseDuration = perf.duration(
      const Duration(milliseconds: 60),
      systemDisableAnimations: systemDisableAnimations,
    );
    final menuBackdropFilter = perf.backdropFilter;
    final switchDuration = perf.duration(
      const Duration(milliseconds: 180),
      systemDisableAnimations: systemDisableAnimations,
    );
    final popoverReverseDuration = perf.duration(
      const Duration(milliseconds: 30),
      systemDisableAnimations: systemDisableAnimations,
    );
    final colorScheme = deriveShadColorScheme(
      accentColor,
      isDark ? Brightness.dark : Brightness.light,
    );
    return ShadThemeData(
      brightness: isDark ? Brightness.dark : Brightness.light,
      colorScheme: colorScheme,
      secondaryButtonTheme: ShadButtonTheme(
        backgroundColor: tokens.secondary,
        hoverBackgroundColor: tokens.isDark
            ? LyraColors.charcoal700
            : tokens.secondary.elevate(6, isDark: tokens.isDark),
        foregroundColor: tokens.text,
      ),
      outlineButtonTheme: ShadButtonTheme(
        foregroundColor: tokens.text,
        hoverForegroundColor: tokens.text,
        hoverBackgroundColor: tokens.accent,
      ),
      ghostButtonTheme: ShadButtonTheme(
        hoverBackgroundColor: tokens.accent,
        foregroundColor: tokens.textMuted,
        hoverForegroundColor: tokens.text,
      ),
      switchTheme: ShadSwitchTheme(
        duration: switchDuration == Duration.zero
            ? const Duration(milliseconds: 1)
            : switchDuration,
      ),
      popoverTheme: ShadPopoverTheme(
        reverseDuration: popoverReverseDuration == Duration.zero
            ? const Duration(milliseconds: 1)
            : popoverReverseDuration,
      ),
      contextMenuTheme: ShadContextMenuTheme(
        constraints: const BoxConstraints(minWidth: 180),
        padding: const EdgeInsets.symmetric(vertical: 4.0, horizontal: 4.0),
        itemPadding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
        popoverReverseDuration: menuReverseDuration,
        filter: menuBackdropFilter,
        effects: menuAnimDuration > Duration.zero
            ? [
                FadeEffect(
                  duration: menuAnimDuration,
                  curve: Curves.easeOutCubic,
                ),
                ScaleEffect(
                  begin: const Offset(0.98, 0.98),
                  end: const Offset(1.0, 1.0),
                  duration: menuAnimDuration,
                  curve: Curves.easeOutCubic,
                ),
              ]
            : const [],
        decoration: ShadDecoration(
          color: perf.surfaceColor(
            tokens.card,
            translucentAlpha: menuBackdropFilter != null
                ? (isDark ? 0.72 : 0.80)
                : 0.92,
          ),
          border: ShadBorder.all(
            color: perf.surfaceColor(tokens.border, translucentAlpha: 0.8),
            width: 1.0,
            radius: BorderRadius.circular(6.0),
          ),
        ),
        // When ShadPopover wraps ShadDecorator inside ClipRRect(BackdropFilter),
        // any BoxShadow on ShadDecorator gets clipped inward and muddies the
        // frosted glass interior. Omit shadows when backdrop blur is active.
        shadows: menuBackdropFilter != null
            ? const []
            : perf.shadows([
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.20),
                  blurRadius: 16.0,
                  offset: const Offset(0, 8),
                  spreadRadius: -2.0,
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 6.0,
                  offset: const Offset(0, 2),
                  spreadRadius: 0,
                ),
              ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accentColor = widget.preferencesService?.accentColor ?? 'zinc';
    final perf = _currentPerformanceConfig;
    final outerDisableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final outerMenuAnimDuration = perf.duration(
      const Duration(milliseconds: 100),
      systemDisableAnimations: outerDisableAnimations,
    );
    // ShadPopover.initState() initializes its AnimationController with
    // Animate.defaultDuration before ShadPortal mounts ShadAnimate.
    // Syncing Animate.defaultDuration ensures the very first open of any
    // context menu or popover honors the scaled duration instead of 300ms.
    Animate.defaultDuration = outerMenuAnimDuration == Duration.zero
        ? const Duration(milliseconds: 1)
        : outerMenuAnimDuration;
    final lightTokens = deriveLyraThemeTokens(accentColor, false);
    final darkTokens = deriveLyraThemeTokens(accentColor, true);
    final lightShadTheme = _buildShadTheme(
      isDark: false,
      tokens: lightTokens,
      accentColor: accentColor,
      perf: perf,
      systemDisableAnimations: outerDisableAnimations,
    );
    final darkShadTheme = _buildShadTheme(
      isDark: true,
      tokens: darkTokens,
      accentColor: accentColor,
      perf: perf,
      systemDisableAnimations: outerDisableAnimations,
    );

    return ValueListenableBuilder<ThemeMode>(
      valueListenable: _themeModeNotifier,
      builder: (context, themeMode, _) {
        return ShadApp(
          title: 'Lyra Desktop',
          debugShowCheckedModeBanner: false,
          themeMode: themeMode,
          theme: lightShadTheme,
          darkTheme: darkShadTheme,
          home: Builder(
            builder: (homeContext) {
              final platformBrightness =
                  MediaQuery.maybePlatformBrightnessOf(homeContext) ??
                  WidgetsBinding.instance.platformDispatcher.platformBrightness;
              final isDark =
                  themeMode == ThemeMode.dark ||
                  (themeMode == ThemeMode.system &&
                      platformBrightness == Brightness.dark);
              final systemDisableAnimations =
                  MediaQuery.maybeDisableAnimationsOf(homeContext) ??
                  outerDisableAnimations;
              final menuAnimDuration = perf.duration(
                const Duration(milliseconds: 100),
                systemDisableAnimations: systemDisableAnimations,
              );
              Animate.defaultDuration = menuAnimDuration == Duration.zero
                  ? const Duration(milliseconds: 1)
                  : menuAnimDuration;
              final tokens = isDark ? darkTokens : lightTokens;
              final shadTheme =
                  systemDisableAnimations == outerDisableAnimations
                  ? (isDark ? darkShadTheme : lightShadTheme)
                  : _buildShadTheme(
                      isDark: isDark,
                      tokens: tokens,
                      accentColor: accentColor,
                      perf: perf,
                      systemDisableAnimations: systemDisableAnimations,
                    );

              return ShadTheme(
                data: shadTheme,
                child: LyraDesignSystemScope(
                  factory: _shadcnFactory,
                  tokens: tokens,
                  performance: perf,
                  themeModeNotifier: _themeModeNotifier,
                  child: AppShell(
                    musicService: _musicService,
                    preferencesService: widget.preferencesService,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

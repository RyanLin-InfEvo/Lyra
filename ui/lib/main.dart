// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Compile-time flag forcing mock backend mode (`--dart-define=LYRA_MOCK=true`).
const bool kForceMock = bool.fromEnvironment('LYRA_MOCK', defaultValue: false);

/// Determines whether the application should operate in mock backend mode.
bool shouldUseMockMode({bool isWeb = kIsWeb, bool forceMock = kForceMock}) =>
    isWeb || forceMock;

/// Initializes [LyraBridge] before building the application shell.
Future<void> initializeLyraBridge({
  LyraBridge? bridge,
  bool? useMockMode,
  Future<String?> Function()? storageRootResolver,
}) async {
  final targetBridge = bridge ?? LyraBridge.instance;
  final mockMode = useMockMode ?? shouldUseMockMode();

  if (mockMode) {
    await targetBridge.initialize(forceMock: true);
    debugPrint('[Lyra] LyraBridge initialized in mock mode');
    return;
  }

  final resolver = storageRootResolver ?? resolveLyraStorageRoot;
  final storageRoot = await resolver();
  await targetBridge.initialize(
    storageRoot: storageRoot,
    enableMockFallback: true,
  );
  debugPrint(
    '[Lyra] LyraBridge initialized '
    '(isMockMode=${targetBridge.isMockMode}, storageRoot=$storageRoot)',
  );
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
  PreferencesService preferencesService;
  try {
    final prefs = await SharedPreferences.getInstance();
    preferencesService = SharedPreferencesService(prefs);
    debugPrint(
      '[Lyra] PreferencesService initialized: SharedPreferencesService',
    );
  } catch (e, stack) {
    debugPrint('[Lyra] SharedPreferences initialization failed: $e\n$stack');
    preferencesService = InMemoryPreferencesService();
  }
  runApp(LyraApp(preferencesService: preferencesService));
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
  late final MusicService _musicService;
  final ShadcnFactory _shadcnFactory = const ShadcnFactory();

  @override
  void initState() {
    super.initState();
    _musicService = widget.musicService ?? CoreMusicService();
    _currentAccentColor = widget.preferencesService?.accentColor ?? 'zinc';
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

  @override
  Widget build(BuildContext context) {
    return ShadApp(
      title: 'Lyra Desktop',
      debugShowCheckedModeBanner: false,
      home: ValueListenableBuilder<ThemeMode>(
        valueListenable: _themeModeNotifier,
        builder: (context, themeMode, _) {
          final platformBrightness =
              MediaQuery.maybePlatformBrightnessOf(context) ??
              WidgetsBinding.instance.platformDispatcher.platformBrightness;
          final isDark =
              themeMode == ThemeMode.dark ||
              (themeMode == ThemeMode.system &&
                  platformBrightness == Brightness.dark);
          final accentColor = widget.preferencesService?.accentColor ?? 'zinc';
          final tokens = deriveLyraThemeTokens(accentColor, isDark);
          final colorScheme = deriveShadColorScheme(
            accentColor,
            isDark ? Brightness.dark : Brightness.light,
          );
          final shadTheme = ShadThemeData(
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
            switchTheme: const ShadSwitchTheme(
              duration: Duration(milliseconds: 180),
            ),
            popoverTheme: const ShadPopoverTheme(
              reverseDuration: Duration(milliseconds: 50),
            ),
            contextMenuTheme: ShadContextMenuTheme(
              constraints: const BoxConstraints(minWidth: 180),
              padding: const EdgeInsets.symmetric(
                vertical: 4.0,
                horizontal: 4.0,
              ),
              itemPadding: const EdgeInsets.symmetric(
                horizontal: 8.0,
                vertical: 6.0,
              ),
              popoverReverseDuration: const Duration(milliseconds: 50),
              effects: [
                FadeEffect(
                  duration: const Duration(milliseconds: 80),
                  curve: Curves.easeOutCubic,
                ),
                ScaleEffect(
                  begin: const Offset(0.98, 0.98),
                  end: const Offset(1.0, 1.0),
                  duration: const Duration(milliseconds: 80),
                  curve: Curves.easeOutCubic,
                ),
              ],
              decoration: ShadDecoration(
                color: tokens.card.withValues(alpha: 0.92),
                border: ShadBorder.all(
                  color: tokens.border.withValues(alpha: 0.8),
                  width: 1.0,
                  radius: BorderRadius.circular(6.0),
                ),
              ),
              shadows: [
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
              ],
            ),
          );

          return ShadTheme(
            data: shadTheme,
            child: LyraDesignSystemScope(
              factory: _shadcnFactory,
              tokens: tokens,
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
  }
}

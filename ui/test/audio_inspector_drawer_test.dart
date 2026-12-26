// SPDX-FileCopyrightText: 2026 Tzu-Ting Lin
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import 'package:ui/design_system/factory/lyra_design_system_scope.dart';
import 'package:ui/design_system/factory/shadcn_factory.dart';
import 'package:ui/design_system/tokens/lyra_tokens.dart';
import 'package:ui/design_system/widgets/lyra_badge.dart';
import 'package:ui/design_system/widgets/lyra_button.dart';
import 'package:ui/design_system/widgets/lyra_copy_button.dart';
import 'package:ui/design_system/widgets/lyra_input.dart';
import 'package:ui/design_system/widgets/lyra_skeleton.dart';
import 'package:ui/design_system/widgets/lyra_spinner.dart';
import 'package:ui/features/inspector/audio_inspector_drawer.dart';
import 'package:ui/features/models/asset.dart';
import 'package:ui/features/models/audio.dart';
import 'package:ui/features/models/image_asset.dart';
import 'package:ui/features/models/source_data.dart';
import 'package:ui/core/models/waveform_data.dart';
import 'package:ui/features/models/album.dart';
import 'package:ui/features/models/artist.dart';
import 'package:ui/features/models/tag.dart';
import 'package:ui/features/models/track.dart';
import 'package:ui/features/models/work.dart';
import 'package:ui/features/player/controllers/playback_queue_controller.dart';
import 'package:ui/features/player/views/components/waveform_scrubber.dart';
import 'package:ui/features/player/views/now_playing_view.dart';
import 'package:ui/core/bridge/lyra_bridge.dart';
import 'helpers/stub_lyra_bridge.dart';
import 'package:ui/features/services/core_music_service.dart';
import 'package:ui/features/services/music_service.dart';

Widget _buildAudioInspectorTestWidget({
  Track? track,
  String? albumId,
  Asset? asset,
  Audio? initialAudio,
  MusicService? musicService,
  PlaybackQueueController? playbackController,
  VoidCallback? onClose,
  void Function(String newPcmHash)? onActiveAudioChanged,
  void Function(Track updatedTrack)? onTrackUpdated,
  VoidCallback? onTrackArtistsUpdated,
  void Function(Track updatedTrack, String? albumId)? onTrackUpdatedForAlbum,
  ValueNotifier<ThemeMode>? themeNotifier,
  double? width,
  int catalogRevision = 0,
}) {
  final themeModeNotifier =
      themeNotifier ?? ValueNotifier<ThemeMode>(ThemeMode.dark);
  const factory = ShadcnFactory();

  return ShadApp(
    title: 'Lyra Test',
    debugShowCheckedModeBanner: false,
    home: ValueListenableBuilder<ThemeMode>(
      valueListenable: themeModeNotifier,
      builder: (context, themeMode, _) {
        final isDark = themeMode == ThemeMode.dark;
        final tokens = isDark
            ? LyraThemeTokens.dark()
            : LyraThemeTokens.light();
        final shadTheme = ShadThemeData(
          brightness: isDark ? Brightness.dark : Brightness.light,
          colorScheme: isDark
              ? const ShadZincColorScheme.dark()
              : const ShadZincColorScheme.light(),
        );

        return ShadTheme(
          data: shadTheme,
          child: LyraDesignSystemScope(
            factory: factory,
            tokens: tokens,
            themeModeNotifier: themeModeNotifier,
            child: Scaffold(
              body: LayoutBuilder(
                builder: (context, constraints) {
                  return Row(
                    children: [
                      const Expanded(child: SizedBox()),
                      AudioInspectorDrawer(
                        track: track,
                        albumId: albumId,
                        asset: asset,
                        initialAudio: initialAudio,
                        musicService: musicService,
                        playbackController: playbackController,
                        onClose: onClose ?? () {},
                        onActiveAudioChanged: onActiveAudioChanged,
                        onTrackUpdated: onTrackUpdated,
                        onTrackArtistsUpdated: onTrackArtistsUpdated,
                        onTrackUpdatedForAlbum: onTrackUpdatedForAlbum,
                        width: width,
                        catalogRevision: catalogRevision,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    ),
  );
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets(
    'AudioInspectorDrawer renders empty state when no entity is provided',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAudioInspectorTestWidget());
      await tester.pumpAndSettle();

      expect(find.text('No Entity Selected'), findsOneWidget);
      expect(find.text('Inspector'), findsOneWidget);
    },
  );

  testWidgets(
    'AudioInspectorDrawer renders audio versions and allows switching active audio',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final service = CoreMusicService(bridge: _createInspectorStubBridge());
      final tracks = await service.getTracks();
      final track = tracks.firstWhere((t) => t.id == 'trk-001');

      String? switchedHash;

      await tester.pumpWidget(
        _buildAudioInspectorTestWidget(
          track: track,
          musicService: service,
          onActiveAudioChanged: (newHash) {
            switchedHash = newHash;
          },
        ),
      );
      await tester.pumpAndSettle();

      // Verify Track Metadata
      expect(find.text('Hotel California (Live on MTV 1994)'), findsOneWidget);
      expect(find.text('Eagles • Hell Freezes Over'), findsOneWidget);

      // Verify Audio Versions Section
      expect(find.text('Audio Versions'), findsOneWidget);
      expect(find.text('4 versions'), findsNothing);

      // Verify Badges and clean version labels (no duplicate 'Master · ...')
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Master'), findsOneWidget);
      expect(find.text('24-bit/96kHz'), findsOneWidget);
      expect(find.text('FLAC (Lossless) · 24-bit/96kHz'), findsOneWidget);
      expect(find.text('WAV (Lossless) · 16-bit/44.1kHz'), findsOneWidget);
      expect(find.text('FLAC (Lossless) · 24-bit/192kHz'), findsOneWidget);
      expect(find.text('MP3 (Lossy) · 16-bit/44.1kHz'), findsOneWidget);
      expect(
        find.text('Master · FLAC (Lossless) · 24-bit/96kHz'),
        findsNothing,
      );

      // Verify initially inspected version specs (Master: 24-bit/96kHz)
      expect(find.text('96 kHz'), findsWidgets);
      expect(find.text('24-bit PCM'), findsWidgets);

      // "Set as Active Audio" should not be visible while inspecting the active version
      expect(find.text('Set as Active Audio'), findsNothing);

      // Tap the second version (16-bit/44.1kHz CD WAV)
      final cdVersion = find.text('WAV (Lossless) · 16-bit/44.1kHz');
      expect(cdVersion, findsOneWidget);
      await tester.tap(cdVersion);
      await tester.pumpAndSettle();

      // Inspected specs should now update to 44.1 kHz / 16-bit PCM
      expect(find.text('44.1 kHz'), findsWidgets);
      expect(find.text('16-bit PCM'), findsWidgets);

      // "Set as Active Audio" button should now be visible
      final setActiveBtn = find.text('Set as Active Audio');
      expect(setActiveBtn, findsOneWidget);

      // Tap "Set as Active Audio"
      await tester.tap(setActiveBtn);
      await tester.pumpAndSettle();

      // Verify callback fired
      expect(
        switchedHash,
        equals(
          '7f83b16500000000000000000000000000000000000000000000000000004416',
        ),
      );

      // "Set as Active Audio" button should now disappear as it's now active
      expect(find.text('Set as Active Audio'), findsNothing);
    },
  );

  testWidgets('AudioInspectorDrawer adapts to Light and Dark modes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final service = CoreMusicService(bridge: _createInspectorStubBridge());
    final tracks = await service.getTracks();
    final track = tracks.first;
    final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);

    // Dark mode
    await tester.pumpWidget(
      _buildAudioInspectorTestWidget(
        track: track,
        musicService: service,
        themeNotifier: themeNotifier,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Inspector'), findsOneWidget);

    // Switch to Light mode
    themeNotifier.value = ThemeMode.light;
    await tester.pumpAndSettle();
    expect(find.text('Inspector'), findsOneWidget);
  });

  testWidgets(
    'AudioInspectorDrawer copy button maintains stable container and text size when clicked',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final service = CoreMusicService(bridge: _createInspectorStubBridge());
      final tracks = await service.getTracks();
      final track = tracks.firstWhere((t) => t.id == 'trk-001');

      await tester.pumpWidget(
        _buildAudioInspectorTestWidget(track: track, musicService: service),
      );
      await tester.pumpAndSettle();

      final copyButtonFinder = find.byType(LyraCopyButton).first;
      expect(copyButtonFinder, findsOneWidget);

      final rowFinder = find
          .ancestor(of: copyButtonFinder, matching: find.byType(Row))
          .first;

      final initialRowSize = tester.getSize(rowFinder);
      final initialButtonSize = tester.getSize(copyButtonFinder);

      expect(initialButtonSize.width, equals(28.0));
      expect(initialButtonSize.height, equals(28.0));

      final containerFinder = find.descendant(
        of: copyButtonFinder,
        matching: find.byType(AnimatedContainer),
      );
      final visualSize = tester.getSize(containerFinder);
      expect(visualSize.width, equals(24.0));
      expect(visualSize.height, equals(24.0));

      // Mock platform clipboard so LyraCopyButton._handleCopy completes in VM tests
      var clipboardCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboardCalled = true;
              return null;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      // Scroll into view and tap copy button
      await tester.ensureVisible(copyButtonFinder);
      await tester.pumpAndSettle();
      await tester.tap(copyButtonFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Verify tap wrote to clipboard, toggled copied state, and preserved sizes
      expect(clipboardCalled, isTrue);
      expect(
        find.descendant(
          of: copyButtonFinder,
          matching: find.byIcon(LucideIcons.check),
        ),
        findsOneWidget,
      );
      expect(tester.getSize(copyButtonFinder), equals(initialButtonSize));
      expect(tester.getSize(rowFinder), equals(initialRowSize));

      await tester.pumpAndSettle();
      expect(tester.getSize(copyButtonFinder), equals(initialButtonSize));
      expect(tester.getSize(rowFinder), equals(initialRowSize));
    },
  );

  testWidgets(
    'AudioInspectorDrawer adapts width dynamically according to screen constraints',
    (tester) async {
      final drawerFinder = find.byType(AudioInspectorDrawer);

      // 1. Wide desktop (1400px >= 1200px) -> 420px
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(_buildAudioInspectorTestWidget());
      await tester.pumpAndSettle();
      expect(tester.getSize(drawerFinder).width, equals(420.0));

      // 2. Compact desktop (1000px < 1200px) -> 1000 * 0.35 = 350px
      tester.view.physicalSize = const Size(1000, 900);
      await tester.pumpWidget(_buildAudioInspectorTestWidget());
      await tester.pumpAndSettle();
      expect(tester.getSize(drawerFinder).width, equals(350.0));

      // 3. Small screen (800px < 1200px) -> clamped to min 320px (800 * 0.35 = 280 -> 320)
      tester.view.physicalSize = const Size(800, 900);
      await tester.pumpWidget(_buildAudioInspectorTestWidget());
      await tester.pumpAndSettle();
      expect(tester.getSize(drawerFinder).width, equals(320.0));
    },
  );

  group('Audio Metadata Tag Editor', () {
    testWidgets(
      'AudioInspectorDrawer shows Edit button for track, toggles edit mode, and populates form fields',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // 1. Verify Edit button is visible when inspecting a track
        final editButton = find.widgetWithText(LyraButton, 'Edit');
        expect(editButton, findsOneWidget);
        expect(find.text('Edit'), findsOneWidget);

        // Edit form should NOT be visible initially
        expect(find.text('Edit Metadata'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Save'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Cancel'), findsNothing);

        // 2. Click Edit button
        await tester.tap(editButton);
        await tester.pumpAndSettle();

        // 3. Verify Edit mode toggled
        expect(find.text('Edit Metadata'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Save'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Cancel'), findsOneWidget);

        // 4. Verify form fields are pre-populated with current values
        expect(
          find.byKey(const Key('inspector_edit_title_input')),
          findsWidgets,
        );
        expect(
          find.text('Hotel California (Live on MTV 1994)'),
          findsOneWidget,
        );
        expect(find.text('Eagles'), findsOneWidget);
        expect(find.text('Hell Freezes Over'), findsOneWidget);
        expect(find.text('1994'), findsOneWidget);
        expect(find.text('6'), findsOneWidget);
        expect(find.text('Classic Rock'), findsOneWidget);
        expect(find.text('T-070.789.012-3'), findsOneWidget);
        expect(find.text('USPR37600010'), findsOneWidget);
      },
    );

    testWidgets(
      'AudioInspectorDrawer does not show Edit button when inspecting CAS Asset only',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final casObjects = await service.getCasObjects();
        final asset = casObjects.first;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(asset: asset, musicService: service),
        );
        await tester.pumpAndSettle();

        expect(find.text('CAS Asset'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsNothing);
        expect(find.text('Edit'), findsNothing);
      },
    );

    testWidgets(
      'AudioInspectorDrawer editing fields and clicking Save updates track via service and callback',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        Track? updatedCallbackTrack;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            onTrackUpdated: (updated) {
              updatedCallbackTrack = updated;
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Change Title, Artist, Album, Year, Track Number, ISWC
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Hotel California (2026 Master)',
        );
        await tester.tap(find.byKey(const Key('inspector_artist_remove_0')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('inspector_edit_artist_input')).first,
          'The Eagles Remastered',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_album_input')).first,
          'Hell Freezes Over (Deluxe Edition)',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_year_input')).first,
          '2026',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_track_number_input')).first,
          '12',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_iswc_input')).first,
          'T-999.888.777-1',
        );
        await tester.pumpAndSettle();

        // Tap Save button to open diff confirmation dialog
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Verify Diff confirmation dialog appeared
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
        expect(find.text('Confirm Metadata Changes'), findsOneWidget);

        // Tap Confirm & Save in dialog
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        // 1. Verify edit mode exited
        expect(find.text('Edit Metadata'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);

        // 2. Verify callback was invoked with updated track data
        expect(updatedCallbackTrack, isNotNull);
        expect(
          updatedCallbackTrack!.title,
          equals('Hotel California (2026 Master)'),
        );
        expect(
          updatedCallbackTrack!.artistName,
          equals('The Eagles Remastered'),
        );
        expect(
          updatedCallbackTrack!.albumTitle,
          equals('Hell Freezes Over (Deluxe Edition)'),
        );
        expect(updatedCallbackTrack!.recordingYear, equals(2026));
        expect(updatedCallbackTrack!.trackNumber, equals(12));
        expect(updatedCallbackTrack!.iswc, equals('T-070.789.012-3'));

        // 3. Verify service was updated
        final updatedInService = (await service.getTracks()).firstWhere(
          (t) => t.id == 'trk-001',
        );
        expect(
          updatedInService.title,
          equals('Hotel California (2026 Master)'),
        );
        expect(updatedInService.artistName, equals('The Eagles Remastered'));
        expect(
          updatedInService.albumTitle,
          equals('Hell Freezes Over (Deluxe Edition)'),
        );
        expect(updatedInService.recordingYear, equals(2026));
        expect(updatedInService.trackNumber, equals(12));
        expect(updatedInService.iswc, equals('T-070.789.012-3'));

        // 4. Verify drawer summary updated to new values
        expect(find.text('Hotel California (2026 Master)'), findsOneWidget);
        expect(
          find.text(
            'The Eagles Remastered • Hell Freezes Over (Deluxe Edition)',
          ),
          findsOneWidget,
        );
        expect(find.text('2026'), findsOneWidget);
      },
    );

    testWidgets(
      'AudioInspectorDrawer clicking Cancel reverts form changes without updating track',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        Track? updatedCallbackTrack;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            onTrackUpdated: (updated) {
              updatedCallbackTrack = updated;
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Change text in title input
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Cancelled Title Change',
        );
        await tester.pumpAndSettle();

        // Tap Cancel
        await tester.tap(find.widgetWithText(LyraButton, 'Cancel'));
        await tester.pumpAndSettle();

        // 1. Verify edit mode exited
        expect(find.text('Edit Metadata'), findsNothing);

        // 2. Verify callback was NOT called
        expect(updatedCallbackTrack, isNull);

        // 3. Verify original title is retained
        expect(
          find.text('Hotel California (Live on MTV 1994)'),
          findsOneWidget,
        );
        expect(find.text('Cancelled Title Change'), findsNothing);

        // 4. Verify service still has original data
        final inService = (await service.getTracks()).firstWhere(
          (t) => t.id == 'trk-001',
        );
        expect(inService.title, equals('Hotel California (Live on MTV 1994)'));

        // 5. Re-entering edit mode shows original data
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();
        expect(
          find.text('Hotel California (Live on MTV 1994)'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'AudioInspectorDrawer autocomplete suggests existing artists and allows selection',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Type 'Miles' in Artist field
        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.enterText(artistInput, 'Miles');
        await tester.pumpAndSettle();

        // Autocomplete option for Miles Davis should be visible in dropdown
        final milesOption = find.text('Miles Davis');
        expect(milesOption, findsWidgets);

        // Tap 'Miles Davis' in dropdown
        await tester.tap(milesOption.first);
        await tester.pumpAndSettle();

        // Verify 'Miles Davis' was added as an artist chip row
        expect(
          tester
              .widget<Text>(find.byKey(const Key('inspector_artist_name_1')))
              .data,
          equals('Miles Davis'),
        );
      },
    );

    testWidgets(
      'AudioInspectorDrawer autocomplete allows creating custom non-existing artist',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Type custom artist name not in mock database
        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.enterText(artistInput, 'Radiohead');
        await tester.pumpAndSettle();

        // Dropdown option 'Create "Radiohead"' should appear
        final createOption = find.byKey(
          const Key('autocomplete_option_create_Radiohead'),
        );
        expect(createOption, findsOneWidget);

        // Tap the create option
        await tester.tap(createOption);
        await tester.pumpAndSettle();

        // Verify 'Radiohead' was added as an artist chip row
        expect(
          tester
              .widget<Text>(find.byKey(const Key('inspector_artist_name_1')))
              .data,
          equals('Radiohead'),
        );
      },
    );

    testWidgets(
      'AudioInspectorDrawer autocomplete suggests existing albums and allows custom creation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Type 'Kind' in Album field
        final albumInput = find
            .byKey(const Key('inspector_edit_album_input'))
            .first;
        await tester.enterText(albumInput, 'Kind');
        await tester.pumpAndSettle();

        // Verify existing album 'Kind of Blue' is shown
        final kindOption = find.text('Kind of Blue');
        expect(kindOption, findsWidgets);

        // Tap 'Kind of Blue' option
        await tester.tap(kindOption.first);
        await tester.pumpAndSettle();
        expect(find.widgetWithText(LyraInput, 'Kind of Blue'), findsOneWidget);

        // Now enter custom album name
        await tester.enterText(albumInput, 'In Rainbows');
        await tester.pumpAndSettle();

        // Create option appears
        final createAlbumOption = find.byKey(
          const Key('autocomplete_option_create_In Rainbows'),
        );
        expect(createAlbumOption, findsOneWidget);

        await tester.tap(createAlbumOption);
        await tester.pumpAndSettle();
        expect(find.widgetWithText(LyraInput, 'In Rainbows'), findsOneWidget);
      },
    );

    testWidgets(
      'AudioInspectorDrawer validates ISWC, ISRC, Year, and Track Number fields and prevents saving on error',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Enter invalid values
        await tester.enterText(
          find.byKey(const Key('inspector_edit_iswc_input')).first,
          'invalid-iswc-code',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_isrc_input')).first,
          '12345',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_year_input')).first,
          '3000',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_track_number_input')).first,
          '0',
        );
        await tester.pumpAndSettle();

        // Tap Save
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pumpAndSettle();

        // 1. Verify diff dialog was NOT opened
        expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);

        // 2. Verify all 4 validation error messages are displayed
        expect(
          find.byKey(const Key('inspector_edit_iswc_error')),
          findsOneWidget,
        );
        expect(
          find.text('Invalid ISWC format (e.g. T-123.456.789-0)'),
          findsOneWidget,
        );

        expect(
          find.byKey(const Key('inspector_edit_isrc_error')),
          findsOneWidget,
        );
        expect(
          find.text('Invalid ISRC format (e.g. US-SM1-59-00001)'),
          findsOneWidget,
        );

        expect(
          find.byKey(const Key('inspector_edit_year_error')),
          findsOneWidget,
        );
        expect(find.text('Year must be between 1000 and 2100'), findsOneWidget);

        expect(
          find.byKey(const Key('inspector_edit_track_number_error')),
          findsOneWidget,
        );
        expect(find.text('Track number must be 1 or greater'), findsOneWidget);

        // 3. Fix values to valid standard formats
        await tester.enterText(
          find.byKey(const Key('inspector_edit_iswc_input')).first,
          'T-070.123.456-7',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_isrc_input')).first,
          'US-SM1-59-00001',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_year_input')).first,
          '1994',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_track_number_input')).first,
          '6',
        );
        await tester.pumpAndSettle();

        // 4. Tap Save again
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 5. Diff confirmation dialog opens now that validation passes
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

        // Dismiss dialog
        await tester.tap(find.widgetWithText(LyraButton, 'Cancel').last);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'AudioInspectorDrawer diff confirmation dialog shows side-by-side comparisons and dismisses on Cancel',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Modify title
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Hotel California (Acoustic 2026)',
        );
        await tester.pumpAndSettle();

        // Tap Save
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Verify Diff confirmation dialog
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
        expect(find.text('ORIGINAL (BEFORE)'), findsOneWidget);
        expect(find.text('MODIFIED (AFTER)'), findsOneWidget);
        expect(find.text('Hotel California (Live on MTV 1994)'), findsWidgets);
        expect(find.text('Hotel California (Acoustic 2026)'), findsWidgets);

        // Tap Cancel on diff dialog
        await tester.tap(
          find.byKey(const Key('diff_dialog_cancel_button')).first,
        );
        await tester.pumpAndSettle();

        // Verify dialog is closed and still in edit mode
        expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
        expect(find.text('Edit Metadata'), findsOneWidget);
        expect(
          find.widgetWithText(LyraInput, 'Hotel California (Acoustic 2026)'),
          findsOneWidget,
        );

        // Verify track in service has NOT changed
        final inService = (await service.getTracks()).firstWhere(
          (t) => t.id == 'trk-001',
        );
        expect(inService.title, equals('Hotel California (Live on MTV 1994)'));
      },
    );

    testWidgets(
      'AudioInspectorDrawer exits edit mode cleanly and displays new track when track changes while editing',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final trackA = tracks.firstWhere((t) => t.id == 'trk-001');
        final trackB = tracks.firstWhere((t) => t.id == 'trk-002');

        // Step 1: Pump widget with Track A
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: trackA, musicService: service),
        );
        await tester.pumpAndSettle();

        // Step 2: Tap "Edit" to enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        expect(find.text('Edit Metadata'), findsOneWidget);

        // Focus the artist field and enter text
        await tester.tap(
          find.byKey(const Key('inspector_edit_artist_input')).first,
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_artist_input')).first,
          'Eag',
        );
        await tester.pumpAndSettle();

        // Step 3: Pump widget with Track B
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: trackB, musicService: service),
        );
        await tester.pumpAndSettle();

        // Step 4: Verify Track B is displayed and not hanging
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey<String>('inspector_entity_summary_section'),
            ),
            matching: find.text(trackB.displayTitle),
          ),
          findsOneWidget,
        );
        expect(find.text('Edit Metadata'), findsNothing);
      },
    );

    testWidgets(
      'Inspector edit mode is wrapped in AnimatedSize and AnimatedSwitcher with normal duration and easeInOutCubic curve',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // 1. Verify AnimatedSize configuration
        final animatedSizeFinder = find.byKey(
          const Key('inspector_edit_mode_animated_size'),
        );
        expect(animatedSizeFinder, findsOneWidget);
        final animatedSize = tester.widget<AnimatedSize>(animatedSizeFinder);
        expect(animatedSize.duration, equals(LyraAnimation.normal));
        expect(animatedSize.curve, equals(Curves.easeInOutCubic));
        expect(animatedSize.clipBehavior, equals(Clip.hardEdge));
        expect(animatedSize.alignment, equals(Alignment.topCenter));

        // 2. Verify AnimatedSwitcher configuration
        final switcherFinder = find.byKey(
          const Key('inspector_edit_mode_animated_switcher'),
        );
        expect(switcherFinder, findsOneWidget);
        final switcher = tester.widget<AnimatedSwitcher>(switcherFinder);
        expect(switcher.duration, equals(LyraAnimation.normal));
        expect(switcher.switchInCurve, equals(Curves.easeInOutCubic));
        expect(switcher.switchOutCurve, equals(Curves.easeInOutCubic));
      },
    );

    testWidgets(
      'Toggling edit mode initiates smooth in-flight transition with fade and slide without layout breaks',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Initially in summary view
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);
        expect(find.text('Edit Metadata'), findsNothing);

        // Tap Edit to initiate enter transition
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pump();

        // Mid-flight: advance by 100ms (less than 250ms duration)
        await tester.pump(const Duration(milliseconds: 100));

        // Both outgoing summary and incoming form should coexist during cross-fade transition
        expect(
          find.byKey(const Key('inspector_edit_mode_animated_switcher')),
          findsOneWidget,
        );
        expect(find.text('Edit Metadata'), findsOneWidget);
        expect(find.text(track.displayTitle), findsWidgets);

        // Complete animation
        await tester.pumpAndSettle();

        // Settled: only edit form is present
        expect(find.text('Edit Metadata'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Cancel'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Save'), findsOneWidget);

        // Tap Cancel to initiate exit transition
        await tester.tap(find.widgetWithText(LyraButton, 'Cancel'));
        await tester.pump();

        // Mid-flight exit: advance by 100ms
        await tester.pump(const Duration(milliseconds: 100));

        // Verify transition handles reverse smoothly without exceptions
        expect(tester.takeException(), isNull);

        // Complete animation
        await tester.pumpAndSettle();

        // Settled: only summary is present
        expect(find.text('Edit Metadata'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Cancel'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Save'), findsNothing);
      },
    );

    testWidgets(
      'AnimatedSwitcher layoutBuilder uses Clip.none and guards against null currentChild',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Verify live Stack clipBehavior is Clip.none to let parent AnimatedSize govern clipping
        final stackFinder = find.descendant(
          of: find.byKey(const Key('inspector_edit_mode_animated_switcher')),
          matching: find.byType(Stack),
        );
        expect(stackFinder, findsOneWidget);
        final stack = tester.widget<Stack>(stackFinder);
        expect(stack.clipBehavior, equals(Clip.none));

        // Verify layoutBuilder safely supplies non-positioned anchor child when currentChild is null
        final switcher = tester.widget<AnimatedSwitcher>(
          find.byKey(const Key('inspector_edit_mode_animated_switcher')),
        );
        final renderedStack = switcher.layoutBuilder(null, <Widget>[]) as Stack;
        expect(renderedStack.clipBehavior, equals(Clip.none));
        expect(
          renderedStack.children.any((w) => w is SizedBox && w is! Positioned),
          isTrue,
        );
      },
    );

    testWidgets(
      'Clicking Save immediately disables Save button before dialog settles preventing double-click stacking',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Enter new title to create a diff
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Hotel California (Re-entrancy Test)',
        );
        await tester.pumpAndSettle();

        // Tap Save twice in rapid succession (simulating double click before route transitions)
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.tap(
          find.byKey(const Key('inspector_save_button')).first,
          warnIfMissed: false,
        );
        // Pump 1 frame to trigger immediate submission state without settling dialog
        await tester.pump();

        // Save button must be disabled immediately to prevent double-click re-entrancy and display LyraSpinner
        final saveButton = tester.widget<LyraButton>(
          find.byKey(const Key('inspector_save_button')).first,
        );
        expect(saveButton.onPressed, isNull);

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Exactly one confirmation dialog must be present
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
      },
    );

    testWidgets(
      'Navigating to new track while not editing synchronizes controller text',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track1 = tracks.firstWhere((t) => t.id == 'trk-001');
        final track2 = tracks.firstWhere((t) => t.id == 'trk-002');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track1, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode on track1 to inspect controller instance
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        final titleInput = tester.widget<LyraInput>(
          find.byKey(const Key('inspector_edit_title_input')).first,
        );
        final titleController = titleInput.controller!;
        expect(titleController.text, equals(track1.title));

        // Cancel edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Cancel'));
        await tester.pumpAndSettle();

        // Navigate to track2 while not editing
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track2, musicService: service),
        );
        await tester.pump();

        // Controllers must be synchronized to track2
        expect(titleController.text, equals(track2.title));
      },
    );

    testWidgets(
      'Cancelling edit mode unfocuses active input cleanly via FocusScope',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Focus title input field
        final titleEditable = find.byType(EditableText).first;
        await tester.tap(titleEditable);
        await tester.pumpAndSettle();

        expect(
          tester.widget<EditableText>(titleEditable).focusNode.hasFocus,
          isTrue,
        );

        // Tap Cancel
        await tester.tap(find.widgetWithText(LyraButton, 'Cancel'));
        await tester.pump(); // Frame 1 of exit transition

        // Keyboard focus must be released from text input fields immediately
        expect(
          tester.widget<EditableText>(titleEditable).focusNode.hasFocus,
          isFalse,
        );
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>(),
          isNull,
        );
      },
    );

    testWidgets(
      'Saving metadata preserves fresh live track attributes updated during dialog confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final initialTrack = tracks.firstWhere((t) => t.id == 'trk-001');

        Track? savedResultTrack;
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: initialTrack,
            musicService: service,
            onTrackUpdated: (saved) {
              savedResultTrack = saved;
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Enter new title to make form dirty
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Hotel California (Live Master)',
        );
        await tester.pumpAndSettle();

        // Tap Save to open diff dialog
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

        // While dialog is open, track receives fresh attributes (updated non-PCM metadata: duration and recording location)
        final liveTrack = initialTrack.copyWith(
          durationMs: 315000,
          recordingLocation: 'Live Soundstage',
        );
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: liveTrack,
            musicService: service,
            onTrackUpdated: (saved) {
              savedResultTrack = saved;
            },
          ),
        );
        await tester.pump();

        // Confirm save
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        // Fresh live track attributes must be preserved rather than overwritten by stale initial snapshot
        expect(savedResultTrack, isNotNull);
        expect(savedResultTrack!.pcmHash, equals(initialTrack.pcmHash));
        expect(savedResultTrack!.durationMs, equals(315000));
        expect(savedResultTrack!.recordingLocation, equals('Live Soundstage'));
      },
    );

    testWidgets(
      'Image asset inspection displays preview surface, dimensions, megapixels, and dominant color swatch',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final imageAsset = Asset(
          fileHash: 'img-hash-001',
          mimeType: 'image/jpeg',
          fileSize: 4 * 1024 * 1024,
          createdAt: DateTime(2026, 1, 15, 10, 30),
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            asset: imageAsset,
            musicService: service,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Verify Image Preview Surface is present
        expect(find.byKey(const Key('image_preview_surface')), findsOneWidget);

        // 2. Verify Image Specifications section
        expect(find.text('Image Specifications'), findsOneWidget);
        expect(find.textContaining('3000 × 3000 px'), findsOneWidget);
        expect(find.textContaining('9.0 MP'), findsOneWidget);
        expect(find.text('1:1 (Square)'), findsOneWidget);
        expect(find.text('24-bit RGB'), findsOneWidget);

        // 3. Verify dominant color text and swatch
        expect(find.text('#1E3A8A'), findsOneWidget);
        expect(find.byKey(const Key('dominant_color_swatch')), findsOneWidget);

        // 4. Verify role badge
        expect(find.text('Front Cover'), findsWidgets);
      },
    );

    testWidgets(
      'Image asset inspection suppresses acoustic specifications and waveform scrubber',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final imageAsset = Asset(
          fileHash: 'img-hash-001',
          mimeType: 'image/jpeg',
          fileSize: 4 * 1024 * 1024,
          createdAt: DateTime(2026, 1, 15, 10, 30),
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            asset: imageAsset,
            musicService: service,
          ),
        );
        await tester.pumpAndSettle();

        // Acoustic specifications and scrubber must be suppressed
        expect(find.text('Audio Specifications'), findsNothing);
        expect(find.byType(WaveformScrubber), findsNothing);
        expect(find.text('Audio Versions'), findsNothing);

        // General file storage and provenance sections should still be present
        expect(find.text('File Storage'), findsOneWidget);
        expect(find.text('Source Information'), findsOneWidget);
      },
    );

    testWidgets(
      'Lightbox zoom dialog opens with dedicated zoom toolbar and top-right close button',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final imageAsset = Asset(
          fileHash: 'img-hash-001',
          mimeType: 'image/jpeg',
          fileSize: 4 * 1024 * 1024,
          createdAt: DateTime(2026, 1, 15, 10, 30),
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            asset: imageAsset,
            musicService: service,
          ),
        );
        await tester.pumpAndSettle();

        // Tap the preview surface to open lightbox
        await tester.tap(find.byKey(const Key('image_preview_surface')));
        await tester.pumpAndSettle();

        // 1. Verify lightbox is open
        expect(find.byKey(const Key('image_lightbox_dialog')), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);

        // 2. Old scale toggle removed from header
        expect(find.byKey(const Key('lightbox_scale_toggle')), findsNothing);

        // 3. Top-right close button exists and is symmetrically positioned (8px from top and right of header)
        final closeBtnFinder = find
            .byKey(const Key('lightbox_close_button'))
            .first;
        expect(closeBtnFinder, findsOneWidget);
        final closeBtnRect = tester.getRect(closeBtnFinder);
        final headerContainerFinder = find
            .ancestor(of: closeBtnFinder, matching: find.byType(Container))
            .first;
        final headerRect = tester.getRect(headerContainerFinder);
        expect(headerRect.right - closeBtnRect.right, closeTo(8.0, 0.5));
        expect(closeBtnRect.top - headerRect.top, closeTo(8.0, 0.5));
        expect(closeBtnRect.width, equals(32.0));
        expect(closeBtnRect.height, equals(32.0));

        // 4. Verify dedicated zoom toolbar components exist
        expect(find.byKey(const Key('lightbox_fit_button')), findsWidgets);
        expect(find.byKey(const Key('lightbox_zoom_out')), findsWidgets);
        expect(find.byKey(const Key('lightbox_zoom_slider')), findsOneWidget);
        expect(find.byKey(const Key('lightbox_zoom_in')), findsWidgets);
        expect(
          find.byKey(const Key('lightbox_zoom_percentage_button')),
          findsOneWidget,
        );

        // Initial percentage is 100%
        expect(find.text('100%'), findsOneWidget);

        // 5. Tap zoom-in button increases scale
        await tester.tap(find.byKey(const Key('lightbox_zoom_in')).first);
        await tester.pumpAndSettle();
        expect(find.text('125%'), findsOneWidget);

        // 6. Tap zoom-out button decreases scale
        await tester.tap(find.byKey(const Key('lightbox_zoom_out')).first);
        await tester.pumpAndSettle();
        expect(find.text('100%'), findsOneWidget);

        // 7. Test slider interaction
        final sliderFinder = find.byKey(const Key('lightbox_zoom_slider'));
        expect(sliderFinder, findsOneWidget);
        final sliderWidget = tester.widget<Slider>(sliderFinder);
        expect(sliderWidget.min, equals(0.25));
        expect(sliderWidget.max, equals(8.0));

        // 8. Test percentage selector popup menu
        await tester.tap(
          find.byKey(const Key('lightbox_zoom_percentage_button')),
        );
        await tester.pumpAndSettle();

        // Check preset options in menu
        expect(find.text('Fit'), findsWidgets);
        expect(find.text('25%'), findsOneWidget);
        expect(find.text('50%'), findsOneWidget);
        expect(find.text('100% (1×)'), findsOneWidget);
        expect(find.text('200% (2×)'), findsOneWidget);
        expect(find.text('400% (4×)'), findsOneWidget);
        expect(find.text('800% (8×)'), findsOneWidget);

        // Select 200% (2×)
        await tester.tap(find.text('200% (2×)'));
        await tester.pumpAndSettle();
        expect(find.text('200%'), findsOneWidget);

        // Select 50% from preset menu (scale < 1.0)
        await tester.tap(
          find.byKey(const Key('lightbox_zoom_percentage_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('50%'));
        await tester.pumpAndSettle();
        expect(find.text('50%'), findsOneWidget);
        final iv = tester.widget<InteractiveViewer>(
          find.byType(InteractiveViewer),
        );
        expect(
          iv.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(0.5, 0.01),
        );

        // Select 25% from preset menu (minimum scale < 1.0)
        await tester.tap(
          find.byKey(const Key('lightbox_zoom_percentage_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('25%'));
        await tester.pumpAndSettle();
        expect(find.text('25%'), findsOneWidget);
        expect(
          iv.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(0.25, 0.01),
        );

        // Test slider moving below 1.0 continuously
        final slider = tester.widget<Slider>(
          find.byKey(const Key('lightbox_zoom_slider')),
        );
        slider.onChanged!(0.75);
        await tester.pump();
        slider.onChanged!(0.60);
        await tester.pump();
        slider.onChanged!(0.40);
        await tester.pumpAndSettle();
        expect(find.text('40%'), findsOneWidget);
        expect(
          iv.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(0.40, 0.01),
        );
        expect(iv.transformationController!.value.storage[12].isFinite, isTrue);
        expect(iv.transformationController!.value.storage[13].isFinite, isTrue);

        // 9. Tap Fit button resets scale
        await tester.tap(find.byKey(const Key('lightbox_fit_button')).first);
        await tester.pumpAndSettle();
        expect(find.text('100%'), findsOneWidget);

        // 10. Close dialog via top-right close button
        await tester.tap(find.byKey(const Key('lightbox_close_button')).first);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('image_lightbox_dialog')), findsNothing);
      },
    );

    testWidgets(
      'Lightbox dialog renders without RenderFlex overflow on narrow viewport',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final imageAsset = Asset(
          fileHash: 'img-hash-001',
          mimeType: 'image/jpeg',
          fileSize: 4 * 1024 * 1024,
          createdAt: DateTime(2026, 1, 15, 10, 30),
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            asset: imageAsset,
            musicService: service,
            width: 360,
          ),
        );
        await tester.pumpAndSettle();

        // Tap the preview surface to open lightbox
        await tester.tap(find.byKey(const Key('image_preview_surface')));
        await tester.pumpAndSettle();

        // Verify lightbox is open and no RenderFlex overflow exception occurred
        expect(find.byKey(const Key('image_lightbox_dialog')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Verify zoom toolbar and close button exist
        expect(find.byKey(const Key('lightbox_fit_button')), findsWidgets);
        expect(find.byKey(const Key('lightbox_close_button')), findsWidgets);

        // Close dialog
        await tester.tap(find.byKey(const Key('lightbox_close_button')).first);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('image_lightbox_dialog')), findsNothing);
      },
    );
  });

  group('Audio Versions Loading Stability and Skeleton Placeholder', () {
    testWidgets(
      'Skeleton placeholder is rendered while loading audio versions, maintaining reserved geometry',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final versionsCompleter = Completer<List<Audio>>();
        final delayedService = _DelayedAudioVersionsMusicService(
          versionsCompleter,
        );
        final tracks = await delayedService.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: delayedService,
          ),
        );
        // Pump one frame while versions fetch is pending in background
        await tester.pump();

        // 1. Verify skeleton placeholder is rendered
        final skeletonFinder = find.byKey(const Key('audio_versions_skeleton'));
        final skeletonCardFinder = find.byKey(
          const Key('audio_version_card_skeleton'),
        );
        expect(skeletonFinder, findsOneWidget);
        expect(skeletonCardFinder, findsWidgets);
        expect(find.byType(LyraSkeleton), findsWidgets);

        // 2. Verify skeleton card reserves ~48px height
        final skeletonCardSize = tester.getSize(skeletonCardFinder.first);
        expect(skeletonCardSize.height, equals(48.0));

        // 3. Verify downstream section ("Audio Specifications") is positioned below skeleton
        final specFinder = find.text('Audio Specifications');
        expect(specFinder, findsOneWidget);
        final specTop = tester.getTopLeft(specFinder).dy;
        final skeletonTop = tester.getTopLeft(skeletonFinder).dy;
        expect(specTop, greaterThan(skeletonTop + 48.0));

        // 4. Complete versions future and settle
        final versions = [
          Audio(
            pcmHash: track.pcmHash,
            parentHash: '',
            qualityScore: 99,
            bitDepth: 24,
            sampleRate: 96000,
            channels: 2,
            durationMs: 432000.0,
            assets: [
              Asset(
                fileHash: 'file-001',
                mimeType: 'audio/flac',
                assetType: 'audio',
                fileSize: 10000000,
                createdAt: DateTime(2026, 1, 1),
                verified: true,
              ),
            ],
          ),
        ];
        versionsCompleter.complete(versions);
        await tester.pump();
        await tester.pumpAndSettle();

        // 5. Verify resolved audio versions replaces the skeleton seamlessly
        expect(find.byKey(const Key('audio_versions_skeleton')), findsNothing);
        expect(find.byKey(const Key('audio_versions_section')), findsOneWidget);
        expect(find.text('Audio Versions'), findsOneWidget);
        expect(find.text('Active'), findsOneWidget);
        expect(find.text('Master'), findsOneWidget);
      },
    );

    testWidgets(
      'Pure image asset does not display audio version skeleton or version section while loading or settled',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final versionsCompleter = Completer<List<Audio>>();
        final delayedService = _DelayedAudioVersionsMusicService(
          versionsCompleter,
        );
        final imageAsset = Asset(
          fileHash: 'img-hash-001',
          mimeType: 'image/jpeg',
          fileSize: 4 * 1024 * 1024,
          createdAt: DateTime(2026, 1, 15, 10, 30),
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            asset: imageAsset,
            musicService: delayedService,
          ),
        );
        // Pump frame during loading
        await tester.pump();

        // Skeleton must NOT appear for image asset
        expect(find.byKey(const Key('audio_versions_skeleton')), findsNothing);
        expect(
          find.byKey(const Key('audio_version_card_skeleton')),
          findsNothing,
        );
        expect(find.text('Audio Versions'), findsNothing);

        await tester.pumpAndSettle();

        expect(find.byKey(const Key('audio_versions_skeleton')), findsNothing);
        expect(find.byKey(const Key('audio_versions_section')), findsNothing);
        expect(find.text('Audio Versions'), findsNothing);
      },
    );

    testWidgets(
      'Non-audio non-image asset does not display audio version skeleton',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final textAsset = Asset(
          fileHash: 'txt-hash-001',
          mimeType: 'text/plain',
          fileSize: 1024,
          createdAt: DateTime(2026, 1, 15, 10, 30),
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            asset: textAsset,
            musicService: service,
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('audio_versions_skeleton')), findsNothing);
        expect(
          find.byKey(const Key('audio_version_card_skeleton')),
          findsNothing,
        );

        await tester.pumpAndSettle();

        expect(find.byKey(const Key('audio_versions_skeleton')), findsNothing);
        expect(find.byKey(const Key('audio_versions_section')), findsNothing);
        expect(find.text('Audio Versions'), findsNothing);
      },
    );

    testWidgets(
      'Audio versions section is wrapped in AnimatedSize with fast duration and easeInOutCubic curve',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        final animatedSizeFinder = find.byKey(
          const Key('audio_versions_animated_size'),
        );
        expect(animatedSizeFinder, findsOneWidget);
        final animatedSize = tester.widget<AnimatedSize>(animatedSizeFinder);
        expect(animatedSize.duration, equals(LyraAnimation.fast));
        expect(animatedSize.curve, equals(Curves.easeInOutCubic));
      },
    );

    testWidgets(
      'State caching retains audio versions without clearing when track updates without changing ID',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        expect(find.text('Audio Versions'), findsOneWidget);
        expect(find.byKey(const Key('audio_versions_section')), findsOneWidget);

        // Update track metadata (same ID)
        final updatedTrack = track.copyWith(
          title: 'Hotel California (Updated Title)',
        );
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: updatedTrack,
            musicService: service,
          ),
        );
        await tester.pump();

        // Versions should remain without flashing back to skeleton
        expect(find.byKey(const Key('audio_versions_skeleton')), findsNothing);
        expect(find.byKey(const Key('audio_versions_section')), findsOneWidget);
        expect(find.text('Audio Versions'), findsOneWidget);
      },
    );

    testWidgets(
      'AudioInspectorDrawer._saveEditing() aborts save when track changes while confirmation dialog is pending',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track1 = tracks.firstWhere((t) => t.id == 'trk-001');
        final track2 = tracks.firstWhere((t) => t.id == 'trk-002');

        Track? updatedCallbackTrack;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track1,
            musicService: service,
            onTrackUpdated: (updated) {
              updatedCallbackTrack = updated;
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Modify title
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Mutated Title From Track 1',
        );
        await tester.pumpAndSettle();

        // Click Save -> Dialog opens
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Confirm Metadata Changes'), findsOneWidget);

        // While dialog is open, the parent changes track to track2
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track2,
            musicService: service,
            onTrackUpdated: (updated) {
              updatedCallbackTrack = updated;
            },
          ),
        );
        await tester.pump();

        // Now confirm the dialog
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        // Since track changed during dialog, _saveEditing must abort:
        expect(updatedCallbackTrack, isNull);
        final track2InService = (await service.getTracks()).firstWhere(
          (t) => t.id == 'trk-002',
        );
        expect(
          track2InService.title,
          isNot(equals('Mutated Title From Track 1')),
        );
      },
    );

    testWidgets(
      'AudioInspectorDrawer._selectVersion() ignores stale in-flight results when newer version is selected',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final v1Completer = Completer<SourceData?>();
        final v2Completer = Completer<SourceData?>();

        final v1 = Audio(
          pcmHash: 'pcm-v1',
          parentHash: '',
          qualityScore: 90,
          bitDepth: 24,
          sampleRate: 96000,
          channels: 2,
          durationMs: 200000.0,
          assets: [
            Asset(
              fileHash: 'file-v1',
              mimeType: 'audio/flac',
              fileSize: 1000,
              createdAt: DateTime(2026, 1, 1),
            ),
          ],
        );

        final v2 = Audio(
          pcmHash: 'pcm-v2',
          parentHash: 'pcm-v1',
          qualityScore: 80,
          bitDepth: 16,
          sampleRate: 44100,
          channels: 2,
          durationMs: 200000.0,
          assets: [
            Asset(
              fileHash: 'file-v2',
              mimeType: 'audio/mp3',
              fileSize: 500,
              createdAt: DateTime(2026, 1, 2),
            ),
          ],
        );

        final service = _ControllableVersionMusicService([v1, v2]);
        service.sourceCompleters['file-v1'] = v1Completer;
        service.sourceCompleters['file-v2'] = v2Completer;

        final track = Track(
          id: 'trk-versions-race',
          pcmHash: 'pcm-v1',
          title: 'Race Test',
          artistName: 'Test Artist',
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        // Initial load resolves v1 as active, wait for microtask then AnimatedSize to settle
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Now select v2
        final v2Finder = find.textContaining(v2.shortPcmHash);
        expect(v2Finder, findsOneWidget);
        await tester.ensureVisible(v2Finder);
        await tester.tap(v2Finder);
        await tester.pump();

        // Complete v2 source data first
        v2Completer.complete(
          SourceData(
            id: 'sd-v2',
            fileHash: 'file-v2',
            sourceType: 'digital_download',
            originalPath: '/music/v2.mp3',
            createdAt: DateTime(2026, 1, 1),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Digital Download'), findsOneWidget);

        // Now complete the stale v1 source data with CD-Rip
        v1Completer.complete(
          SourceData(
            id: 'sd-v1',
            fileHash: 'file-v1',
            sourceType: 'cd_rip',
            originalPath: '/music/v1.flac',
            createdAt: DateTime(2026, 1, 1),
          ),
        );
        await tester.pumpAndSettle();

        // Verify stale v1 result did NOT overwrite v2's source data
        expect(find.text('Digital Download'), findsOneWidget);
        expect(find.text('CD-Rip'), findsNothing);
      },
    );

    testWidgets(
      'AudioInspectorDrawer._selectVersion() ignores stale results when track entity changes in-flight',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final v2Completer = Completer<SourceData?>();

        final v1 = Audio(
          pcmHash: 'pcm-v1',
          parentHash: '',
          qualityScore: 90,
          bitDepth: 24,
          sampleRate: 96000,
          channels: 2,
          durationMs: 200000.0,
          assets: [
            Asset(
              fileHash: 'file-v1',
              mimeType: 'audio/flac',
              fileSize: 1000,
              createdAt: DateTime(2026, 1, 1),
            ),
          ],
        );

        final v2 = Audio(
          pcmHash: 'pcm-v2',
          parentHash: 'pcm-v1',
          qualityScore: 80,
          bitDepth: 16,
          sampleRate: 44100,
          channels: 2,
          durationMs: 200000.0,
          assets: [
            Asset(
              fileHash: 'file-v2',
              mimeType: 'audio/mp3',
              fileSize: 500,
              createdAt: DateTime(2026, 1, 2),
            ),
          ],
        );

        final service = _ControllableVersionMusicService([v1, v2]);
        service.sourceCompleters['file-v2'] = v2Completer;

        final track1 = Track(
          id: 'trk-race-1',
          pcmHash: 'pcm-v1',
          title: 'Track 1',
          artistName: 'Artist 1',
        );

        final track2 = Track(
          id: 'trk-race-2',
          pcmHash: 'pcm-other',
          title: 'Track 2',
          artistName: 'Artist 2',
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track1, musicService: service),
        );
        await tester.pumpAndSettle();

        // Tap v2 to start _selectVersion
        await tester.tap(find.textContaining(v2.shortPcmHash));
        await tester.pump();

        // While v2 is in flight, parent switches to track2
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track2, musicService: service),
        );
        await tester.pumpAndSettle();

        // Now v2 completes
        v2Completer.complete(
          SourceData(
            id: 'sd-v2-race',
            fileHash: 'file-v2',
            sourceType: 'vinyl_rip',
            originalPath: '/music/v2.mp3',
            createdAt: DateTime(2026, 1, 1),
          ),
        );
        await tester.pumpAndSettle();

        // Since track changed to track2, v2's source data must NOT be shown
        expect(find.text('Vinyl Rip'), findsNothing);
      },
    );

    testWidgets(
      'Selecting derived audio version without assets queries parent audio details instead of querying CAS asset with PCM hash',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final queriedAssetHashes = <String>[];
        final queriedAudioDetailsHashes = <String>[];

        const masterPcmHash = 'pcm-master-001';
        const derivedPcmHash = 'pcm-derived-002';
        const masterFileHash = 'file-master-real-cas-hash';

        final masterAudio = Audio(
          pcmHash: masterPcmHash,
          parentHash: '',
          qualityScore: 95,
          bitDepth: 24,
          sampleRate: 96000,
          channels: 2,
          durationMs: 240000.0,
          assets: [
            Asset(
              fileHash: masterFileHash,
              mimeType: 'audio/flac',
              assetType: 'audio',
              fileSize: 20000000,
              createdAt: DateTime(2026, 1, 1),
              verified: true,
            ),
          ],
        );

        final derivedAudio = Audio(
          pcmHash: derivedPcmHash,
          parentHash: masterPcmHash,
          qualityScore: 85,
          bitDepth: 16,
          sampleRate: 44100,
          channels: 2,
          durationMs: 240000.0,
          assets: [], // Empty assets, points to parentHash
        );

        final testService = _DomainTopologyMockMusicService(
          versions: [masterAudio, derivedAudio],
          onGetAsset: (hash) => queriedAssetHashes.add(hash),
          onGetAudioDetails: (hash) => queriedAudioDetailsHashes.add(hash),
          masterAudio: masterAudio,
        );

        final track = Track(
          id: 'trk-topo-001',
          pcmHash: masterPcmHash,
          title: 'Topology Test Track',
          artistName: 'Test Artist',
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: testService,
          ),
        );
        await tester.pumpAndSettle();

        // Tap on derived version card
        final derivedCard = find.textContaining(derivedAudio.shortPcmHash);
        expect(derivedCard, findsOneWidget);
        await tester.tap(derivedCard);
        await tester.pumpAndSettle();

        // CRITICAL DOMAIN TOPOLOGY ASSERTION:
        // 1. parentHash (pcm-master-001) MUST NOT be queried as a fileHash in getAsset!
        expect(queriedAssetHashes, isNot(contains(masterPcmHash)));
        // 2. parentHash MUST be passed to getAudioDetails to resolve the parent's audio entity
        expect(queriedAudioDetailsHashes, contains(masterPcmHash));
        // 3. The parent's real fileHash (file-master-real-cas-hash) MUST be queried in getAsset
        expect(queriedAssetHashes, contains(masterFileHash));
      },
    );

    testWidgets(
      'Track with empty pcmHash does not show audio versions skeleton while loading',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableVersionMusicService([]);
        final pendingSourceCompleter = Completer<SourceData?>();
        service.sourceCompleters['file-load-pending'] = pendingSourceCompleter;

        final trackNoPcm = Track(
          id: 'trk-no-pcm',
          pcmHash: '',
          title: 'No Audio Entity Track',
          artistName: 'Draft Artist',
        );

        final pendingAsset = Asset(
          fileHash: 'file-load-pending',
          mimeType: 'audio/flac',
          fileSize: 1000,
          createdAt: DateTime(2026, 1, 1),
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: trackNoPcm,
            asset: pendingAsset,
            musicService: service,
          ),
        );
        await tester.pump();

        // Skeleton MUST NOT be shown because track has empty pcmHash
        expect(find.byKey(const Key('audio_versions_skeleton')), findsNothing);
        expect(
          find.byKey(const Key('audio_version_card_skeleton')),
          findsNothing,
        );
      },
    );

    testWidgets('Digital provenance formats timestamp converted to UTC', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final localTime = DateTime(2026, 1, 15, 10, 30);
      final utcExpected =
          '${localTime.toUtc().toIso8601String().replaceAll('T', ' ').substring(0, 19)} UTC';

      final asset = Asset(
        fileHash: 'test-hash-utc',
        mimeType: 'audio/flac',
        fileSize: 1024,
        createdAt: localTime,
      );

      await tester.pumpWidget(_buildAudioInspectorTestWidget(asset: asset));
      await tester.pumpAndSettle();

      expect(find.text(utcExpected), findsOneWidget);
    });

    testWidgets(
      'Master version secondary badge uses secondaryForeground token for WCAG contrast',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        final masterTextFinder = find.descendant(
          of: find.byType(LyraBadge),
          matching: find.text('Master'),
        );
        expect(masterTextFinder, findsOneWidget);

        final textWidget = tester.widget<Text>(masterTextFinder);
        final tokens = LyraThemeTokens.dark();
        expect(textWidget.style?.color, equals(tokens.secondaryForeground));
        expect(textWidget.style?.color, isNot(equals(tokens.textMuted)));
      },
    );

    testWidgets(
      'LyraSpinner is rendered during Save and Version Switch loading states',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.updateTrackCompleter = Completer<Track>();
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // 1. Verify LyraSpinner during Save button loading
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Verify Save button has no checkmark icon in idle state
        final saveButtonFinder = find.byKey(const Key('inspector_save_button'));
        final idleSaveBtn = tester.widget<LyraButton>(saveButtonFinder.first);
        expect(idleSaveBtn.leading, isNull);
        expect(
          find.descendant(
            of: saveButtonFinder,
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );

        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Title Diff for Spinner Test',
        );
        await tester.pumpAndSettle();

        // Tap Save button -> opens confirmation dialog
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

        // Verify "Confirm & Save" dialog button has no checkmark icon
        final confirmBtnFinder = find.widgetWithText(
          LyraButton,
          'Confirm & Save',
        );
        final confirmBtn = tester.widget<LyraButton>(confirmBtnFinder);
        expect(confirmBtn.leading, isNull);
        expect(
          find.descendant(
            of: confirmBtnFinder,
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );

        // Tap Confirm & Save in dialog
        await tester.tap(confirmBtnFinder);
        // Dialog pops; updateTrack is now in flight
        await tester.pump();

        final saveSpinnerFinder = find.descendant(
          of: find.byKey(const Key('inspector_save_button')),
          matching: find.byType(LyraSpinner),
        );
        expect(saveSpinnerFinder, findsOneWidget);
        expect(find.text('Saving...'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('inspector_save_button')),
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );

        // Complete save
        service.updateTrackCompleter!.complete(
          track.copyWith(title: 'Title Diff for Spinner Test'),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LyraSpinner), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);

        // 2. Verify LyraSpinner during Version Switch button loading
        final cdVersion = find.text('WAV (Lossless) · 16-bit/44.1kHz');
        await tester.tap(cdVersion);
        await tester.pumpAndSettle();

        final setActiveBtn = find.text('Set as Active Audio');
        expect(setActiveBtn, findsOneWidget);

        // Verify "Set as Active Audio" button has no checkmark icon when idle
        final setActiveBtnFinder = find.widgetWithText(
          LyraButton,
          'Set as Active Audio',
        );
        final setActiveWidget = tester.widget<LyraButton>(setActiveBtnFinder);
        expect(setActiveWidget.leading, isNull);
        expect(
          find.descendant(
            of: setActiveBtnFinder,
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );

        service.switchAudioCompleter = Completer<void>();

        await tester.tap(setActiveBtn);
        await tester.pump(); // Enter _isSwitchingActive state

        final switchSpinnerFinder = find.descendant(
          of: find.widgetWithText(LyraButton, 'Switching Audio...'),
          matching: find.byType(LyraSpinner),
        );
        expect(switchSpinnerFinder, findsOneWidget);
        expect(
          find.descendant(
            of: find.widgetWithText(LyraButton, 'Switching Audio...'),
            matching: find.byIcon(LucideIcons.check),
          ),
          findsNothing,
        );

        service.switchAudioCompleter!.complete();
        await tester.pumpAndSettle();

        expect(find.byType(LyraSpinner), findsNothing);
        expect(find.text('Set as Active Audio'), findsNothing);
      },
    );

    testWidgets(
      'Anti-false-positive: Save failure retains edit mode and form input without calling onTrackUpdated',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.failUpdateTrack = true;
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        bool onTrackUpdatedCalled = false;
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            onTrackUpdated: (_) {
              onTrackUpdatedCalled = true;
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Change title
        final titleField = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.enterText(titleField, 'Failed Title Save Attempt');
        await tester.pumpAndSettle();

        // Tap Save
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Confirm save dialog
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        // Must NOT pretend update succeeded:
        expect(onTrackUpdatedCalled, isFalse);
        // Form must remain open in edit mode so user input is not lost
        expect(
          find.byKey(const Key('inspector_edit_title_input')).first,
          findsOneWidget,
        );
        expect(find.text('Failed Title Save Attempt'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsNothing);
        // Loading state must be reset
        expect(find.widgetWithText(LyraButton, 'Saving...'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Save'), findsOneWidget);
      },
    );

    testWidgets(
      'Save loading state resets in finally even if onTrackUpdated throws',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            onTrackUpdated: (_) {
              throw Exception('Callback failure during track update');
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Callback Throw Title',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        // Loading spinner must not be stuck; _isSaving must be false
        expect(find.widgetWithText(LyraButton, 'Saving...'), findsNothing);
      },
    );

    testWidgets(
      'Audio Specifications section header spinner uses textMuted token for contrast while loading',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _DelayedAudioVersionsMusicService(
          Completer<List<Audio>>(),
        );
        final track = Track(
          id: 'trk-001',
          pcmHash: 'pcm-loading-001',
          title: 'Section Spinner Contrast Track',
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pump(); // Start loading, do not settle

        final headerSpinnerFinder = find.descendant(
          of: find.byType(AudioInspectorDrawer),
          matching: find.byType(LyraSpinner),
        );
        expect(headerSpinnerFinder, findsOneWidget);

        final spinner = tester.widget<LyraSpinner>(headerSpinnerFinder);
        final tokens = LyraThemeTokens.dark();
        expect(spinner.color, equals(tokens.textMuted));
      },
    );

    testWidgets(
      'Saving metadata cleanly unfocuses active text input via FocusScope.of(context).unfocus()',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Focus title input field (managed by generic FocusScope, not artist/album focus nodes)
        final titleEditable = find.byType(EditableText).first;
        await tester.tap(titleEditable);
        await tester.enterText(titleEditable, 'Unfocus Test Title');
        await tester.pumpAndSettle();

        expect(
          tester.widget<EditableText>(titleEditable).focusNode.hasFocus,
          isTrue,
        );

        // Tap Save
        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Confirm save
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pump();

        // Focus must be completely unfocused from text fields
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<EditableText>(),
          isNull,
        );
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Switching active audio prevents re-entrant invocation when already in flight',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.switchAudioCompleter = Completer<void>();
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Select non-active version
        final cdVersion = find.text('WAV (Lossless) · 16-bit/44.1kHz');
        await tester.tap(cdVersion);
        await tester.pumpAndSettle();

        final setActiveBtnFinder = find.widgetWithText(
          LyraButton,
          'Set as Active Audio',
        );
        expect(setActiveBtnFinder, findsOneWidget);

        final btnWidget = tester.widget<LyraButton>(setActiveBtnFinder);
        expect(btnWidget.onPressed, isNotNull);

        // First click triggers switch
        btnWidget.onPressed!();
        // Immediate second click (before rebuild or during async operation)
        btnWidget.onPressed!();

        // Must be guarded: switchTrackAudio must only be invoked once
        expect(service.switchAudioCallCount, equals(1));

        service.switchAudioCompleter!.complete();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Rapid double clicking Confirm & Save in _MetadataDiffDialog guards against double popping underlying route',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        final navKey = GlobalKey<NavigatorState>();
        final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        await tester.pumpWidget(
          ShadApp(
            navigatorKey: navKey,
            theme: ShadThemeData(
              brightness: Brightness.dark,
              colorScheme: const ShadZincColorScheme.dark(),
            ),
            home: LyraDesignSystemScope(
              factory: const ShadcnFactory(),
              tokens: LyraThemeTokens.dark(),
              themeModeNotifier: themeNotifier,
              child: const Scaffold(body: Text('Base Root Route')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Push inspector route onto navigator
        navKey.currentState!.push(
          MaterialPageRoute(
            builder: (ctx) => LyraDesignSystemScope(
              factory: const ShadcnFactory(),
              tokens: LyraThemeTokens.dark(),
              themeModeNotifier: themeNotifier,
              child: Scaffold(
                body: AudioInspectorDrawer(
                  track: track,
                  musicService: service,
                  onClose: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AudioInspectorDrawer), findsOneWidget);

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Change title
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'New Title For Double Pop',
        );
        await tester.pumpAndSettle();

        // Click Save -> diff dialog opens
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

        final confirmFinder = find.widgetWithText(LyraButton, 'Confirm & Save');
        final confirmBtn = tester.widget<LyraButton>(confirmFinder);
        expect(confirmBtn.onPressed, isNotNull);

        // Simulate rapid double tap: two invocations of onPressed before the route animation finishes
        confirmBtn.onPressed!();
        confirmBtn.onPressed!();
        await tester.pumpAndSettle();

        // The inspector drawer must NOT have been popped off the navigator
        expect(find.byType(AudioInspectorDrawer), findsOneWidget);
        expect(find.text('Base Root Route'), findsNothing);
      },
    );

    testWidgets(
      'Audio version selection is disabled while switching active audio (_isSwitchingActive is true)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.switchAudioCompleter = Completer<void>();
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Find another version to inspect first
        final cdVersion = find.text('WAV (Lossless) · 16-bit/44.1kHz');
        await tester.tap(cdVersion);
        await tester.pumpAndSettle();

        // Trigger switch active audio
        final setActiveBtn = find.widgetWithText(
          LyraButton,
          'Set as Active Audio',
        );
        await tester.tap(setActiveBtn);
        await tester.pump(); // Start switch, _isSwitchingActive is now true

        // Verify version items in audio_versions_section have onTap == null
        final gestures = tester.widgetList<GestureDetector>(
          find.descendant(
            of: find.byKey(const Key('audio_versions_section')),
            matching: find.byType(GestureDetector),
          ),
        );
        expect(gestures, isNotEmpty);
        for (final gesture in gestures) {
          expect(gesture.onTap, isNull);
        }

        service.switchAudioCompleter!.complete();
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Validates that title is not empty and displays validation error preventing save',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Clear title field (set to whitespace)
        final titleInput = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.enterText(titleInput, '   ');
        await tester.pumpAndSettle();

        // Tap Save
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pumpAndSettle();

        // Dialog must NOT appear
        expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);

        // Validation error must appear
        expect(
          find.byKey(const Key('inspector_edit_title_error')),
          findsOneWidget,
        );
        expect(find.text('Title cannot be empty'), findsOneWidget);
      },
    );

    testWidgets(
      'Normalizes empty or whitespace metadata strings to null in updated track',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        Track? savedTrack;
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            onTrackUpdated: (updated) {
              savedTrack = updated;
            },
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Remove existing artist chip and enter whitespace / empty values
        await tester.tap(find.byKey(const Key('inspector_artist_remove_0')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('inspector_edit_artist_input')).first,
          '   ',
        );
        await tester.enterText(
          find.byKey(const Key('inspector_edit_album_input')).first,
          '',
        );
        await tester.pumpAndSettle();

        // Tap Save
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Confirm save
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        expect(savedTrack, isNotNull);
        expect(savedTrack!.artistName, isNull);
        expect(savedTrack!.albumTitle, isNull);
      },
    );

    testWidgets(
      'Displays error banner in edit form when save fails instead of silent failure',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.failUpdateTrack = true;
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // Modify title
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Title To Cause Error',
        );
        await tester.pumpAndSettle();

        // Tap Save
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Confirm in dialog
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        // Error banner must be visible
        expect(
          find.byKey(const Key('inspector_save_error_banner')),
          findsOneWidget,
        );
        expect(find.textContaining('Database update failed'), findsOneWidget);
      },
    );

    testWidgets(
      'Save button displays LyraSpinner and Saving... for a perceptible feedback duration when saving with standard MockMusicService',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // 1. Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // 2. Modify title to generate metadata diff
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Perceptible Duration Title',
        );
        await tester.pumpAndSettle();

        // 3. Click Save button -> opens confirmation dialog
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

        // 4. Confirm in dialog
        final confirmBtnFinder = find.widgetWithText(
          LyraButton,
          'Confirm & Save',
        );
        await tester.tap(confirmBtnFinder);
        // Pump 1 frame for dialog pop & initiating save
        await tester.pump();

        final saveSpinnerFinder = find.descendant(
          of: find.byKey(const Key('inspector_save_button')),
          matching: find.byType(LyraSpinner),
        );

        // Spinner and "Saving..." must be visible during the minimum perceptible duration
        expect(saveSpinnerFinder, findsOneWidget);
        expect(find.text('Saving...'), findsOneWidget);

        // Advance 200ms (within the 350ms perceptible feedback period)
        await tester.pump(const Duration(milliseconds: 200));

        // Spinner and "Saving..." must still be visible and edit form still active
        expect(saveSpinnerFinder, findsOneWidget);
        expect(find.text('Saving...'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsNothing);

        // Advance another 200ms (400ms total, exceeding the 350ms duration) and settle
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        // After the perceptible period elapses, save finishes and edit mode exits
        expect(find.byType(LyraSpinner), findsNothing);
        expect(find.text('Saving...'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);
        expect(find.text('Perceptible Duration Title'), findsWidgets);
      },
    );

    testWidgets(
      'When saving Track A fails while in-flight and inspected track changes to Track B before failure completes, Track B does not display save error banner',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.updateTrackCompleter = Completer<Track>();
        final tracks = await service.getTracks();
        final trackA = tracks.firstWhere((t) => t.id == 'trk-001');
        final trackB = tracks.firstWhere((t) => t.id == 'trk-002');

        // 1. Render inspector with Track A
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: trackA, musicService: service),
        );
        await tester.pumpAndSettle();

        // 2. Enter edit mode on Track A
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // 3. Modify title on Track A
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Track A Pending Title',
        );
        await tester.pumpAndSettle();

        // 4. Click Save button -> opens confirmation dialog
        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 5. Confirm in dialog -> initiates updateTrack (waiting on updateTrackCompleter)
        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pump();

        // Verify save is in flight for Track A
        expect(find.text('Saving...'), findsOneWidget);

        // 6. While save is in flight, the user switches inspection to Track B
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: trackB, musicService: service),
        );
        await tester.pumpAndSettle();

        // Enter edit mode on Track B
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        // 7. Now Track A's async save operation completes with an error
        service.updateTrackCompleter!.completeError(
          Exception('Database write failed for Track A'),
        );
        await tester.pumpAndSettle();

        // 8. Verify Track B does NOT display Track A's save error banner
        expect(
          find.byKey(const Key('inspector_save_error_banner')),
          findsNothing,
        );
        expect(
          find.textContaining('Database write failed for Track A'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'When switching active audio on Track A is in-flight and inspected track changes to Track B before switch completes, Track B is not overwritten and onActiveAudioChanged is not invoked',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.switchAudioCompleter = Completer<void>();
        final tracks = await service.getTracks();
        final trackA = tracks.firstWhere((t) => t.id == 'trk-001');
        final trackB = tracks.firstWhere((t) => t.id == 'trk-002');

        final trackBVersion2 = Audio(
          pcmHash:
              'e3b0c44200000000000000000000000000000000000000000000000000009624',
          parentHash: trackB.pcmHash,
          qualityScore: 95,
          bitDepth: 24,
          sampleRate: 96000,
          channels: 2,
          durationMs: 562000.0,
          integratedLoudness: -19.0,
          truePeak: -1.0,
          assets: [
            Asset(
              fileHash: 'track-b-v2-file',
              mimeType: 'audio/flac',
              assetType: 'audio',
              fileSize: 190000000,
              createdAt: DateTime(2026, 1, 16, 14, 20),
              verified: true,
            ),
          ],
        );

        final masterB = Audio(
          pcmHash: trackB.pcmHash,
          parentHash: '',
          qualityScore: 98,
          bitDepth: 24,
          sampleRate: 192000,
          channels: 2,
          durationMs: 562000.0,
          integratedLoudness: -18.5,
          truePeak: -1.2,
          assets: [
            Asset(
              fileHash: trackB.pcmHash,
              mimeType: 'audio/flac',
              assetType: 'audio',
              fileSize: 382910400,
              createdAt: DateTime(2026, 1, 16, 14, 20),
              verified: true,
            ),
          ],
        );

        service.customAudioVersions[trackB.pcmHash] = [masterB, trackBVersion2];
        service.customAudioDetails[trackBVersion2.pcmHash] = trackBVersion2;
        service.customAudioDetails[masterB.pcmHash] = masterB;

        String? switchedHash;

        // 1. Render inspector with Track A
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: trackA,
            musicService: service,
            onActiveAudioChanged: (newHash) {
              switchedHash = newHash;
            },
          ),
        );
        await tester.pumpAndSettle();

        // 2. In Track A, select non-active audio version (16-bit/44.1kHz CD WAV)
        final cdVersion = find.text('WAV (Lossless) · 16-bit/44.1kHz');
        expect(cdVersion, findsOneWidget);
        await tester.tap(cdVersion);
        await tester.pumpAndSettle();

        // 3. Tap "Set as Active Audio" on Track A -> initiates switchTrackAudio
        final setActiveBtn = find.widgetWithText(
          LyraButton,
          'Set as Active Audio',
        );
        expect(setActiveBtn, findsOneWidget);
        await tester.tap(setActiveBtn);
        await tester.pump();

        // 4. While switch is in-flight on Track A, change inspected track to Track B
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: trackB,
            musicService: service,
            onActiveAudioChanged: (newHash) {
              switchedHash = newHash;
            },
          ),
        );
        await tester.pumpAndSettle();

        // 5. Complete Track A's audio switch operation
        service.switchAudioCompleter!.complete();
        await tester.pumpAndSettle();

        // 6. Verify onActiveAudioChanged was NOT invoked for the wrong track
        expect(switchedHash, isNull);

        // 7. Verify Track B's specs were not overwritten with Track A's switched version (44.1 kHz / 16-bit)
        expect(find.text('192 kHz'), findsWidgets);
        expect(find.text('44.1 kHz'), findsNothing);

        // 8. Assert Track B does NOT show 'Switching Audio...'
        expect(find.text('Switching Audio...'), findsNothing);

        // 9. Assert Track B's version cards have onTap != null (interactive and not locked)
        final versionDetectors = tester.widgetList<GestureDetector>(
          find.descendant(
            of: find.byKey(const Key('audio_versions_section')),
            matching: find.byType(GestureDetector),
          ),
        );
        expect(versionDetectors.length, greaterThanOrEqualTo(2));
        for (final detector in versionDetectors) {
          expect(detector.onTap, isNotNull);
        }

        // 10. Clicking another version on Track B and activating switch works cleanly
        service.switchAudioCompleter = null;
        final trackBAltVersionFinder = find.text(
          'FLAC (Lossless) · 24-bit/96kHz',
        );
        expect(trackBAltVersionFinder, findsOneWidget);
        await tester.tap(trackBAltVersionFinder);
        await tester.pumpAndSettle();

        final trackBSetActiveBtn = find.widgetWithText(
          LyraButton,
          'Set as Active Audio',
        );
        expect(trackBSetActiveBtn, findsOneWidget);
        await tester.tap(trackBSetActiveBtn);
        await tester.pumpAndSettle();

        expect(switchedHash, equals(trackBVersion2.pcmHash));
        expect(service.switchAudioCallCount, equals(2));
      },
    );

    testWidgets(
      'When Track B initiates a save while Track A slower save finishes in the background, Track B _isSaving is not prematurely extinguished by Track A finally block',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        final tracks = await service.getTracks();
        final trackA = tracks.firstWhere((t) => t.id == 'trk-001');
        final trackB = tracks.firstWhere((t) => t.id == 'trk-002');

        final trackACompleter = Completer<Track>();
        final trackBCompleter = Completer<Track>();
        service.updateTrackCompleters[trackA.id] = trackACompleter;
        service.updateTrackCompleters[trackB.id] = trackBCompleter;

        Track? updatedCallbackTrack;

        // 1. Render inspector with Track A
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: trackA,
            musicService: service,
            onTrackUpdated: (updated) {
              updatedCallbackTrack = updated;
            },
          ),
        );
        await tester.pumpAndSettle();

        // 2. Enter edit mode on Track A, change title, and initiate save
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Track A Renamed',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pump(); // initiates Track A save in background

        // 3. Switch to Track B while Track A save is in flight
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: trackB,
            musicService: service,
            onTrackUpdated: (updated) {
              updatedCallbackTrack = updated;
            },
          ),
        );
        await tester.pumpAndSettle();

        // 4. Enter edit mode on Track B, change title, and initiate save
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Track B Renamed',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pump(); // initiates Track B save in background

        // Verify Track B is currently in saving state
        expect(find.text('Saving...'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Save'), findsNothing);

        // 5. Complete Track A slower save in the background
        trackACompleter.complete(trackA.copyWith(title: 'Track A Renamed'));
        // Pump enough for Track A's Future.wait minFeedbackDuration (350ms) to elapse,
        // but DO NOT complete trackBCompleter.
        await tester.pump(const Duration(milliseconds: 400));

        // 6. Assert Track B's _isSaving was NOT extinguished by Track A's finally block
        expect(find.text('Saving...'), findsOneWidget);
        expect(find.widgetWithText(LyraButton, 'Save'), findsNothing);

        // 7. Complete Track B's save
        trackBCompleter.complete(trackB.copyWith(title: 'Track B Renamed'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        // 8. Track B exits saving and edit mode cleanly
        expect(find.text('Saving...'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);
        expect(updatedCallbackTrack?.title, equals('Track B Renamed'));
      },
    );

    testWidgets(
      'Save button immediately displays LyraSpinner and Saving... in confirmation state, reverts on cancel, and preserves spinner continuously through confirm save',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.updateTrackCompleter = Completer<Track>();
        final tracks = await service.getTracks();
        final track = tracks.first;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // 1. Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        final saveBtnFinder = find.byWidgetPredicate(
          (w) => w is LyraButton && w.key == const Key('inspector_save_button'),
        );
        expect(saveBtnFinder, findsOneWidget);

        // Initial state before tapping Save: leading is null, text is 'Save'
        final initialSaveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(initialSaveBtn.leading, isNull);
        expect(
          find.descendant(of: saveBtnFinder, matching: find.text('Save')),
          findsOneWidget,
        );
        // Clean form: Save button is disabled (onPressed is null)
        expect(initialSaveBtn.onPressed, isNull);

        // Edit title to generate diff -> dirty state
        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Testing Spinner on Confirm',
        );
        await tester.pumpAndSettle();

        final dirtySaveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(dirtySaveBtn.onPressed, isNotNull);

        // 2. Tap Save button -> confirmation state (_isConfirming = true)
        await tester.tap(saveBtnFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Diff dialog must be displayed
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);

        // Requirement: Save button on screen IMMEDIATELY displays [LyraSpinner(size: 14.0)] Saving... and onPressed is null
        final confirmingSaveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(confirmingSaveBtn.onPressed, isNull);
        expect(
          find.descendant(
            of: saveBtnFinder,
            matching: find.byType(LyraSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: saveBtnFinder, matching: find.text('Saving...')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: saveBtnFinder, matching: find.text('Save')),
          findsNothing,
        );

        // 3. Cancel the confirmation dialog
        await tester.tap(
          find.byKey(const Key('diff_dialog_cancel_button')).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        // Confirmation dialog dismissed
        expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);

        // Requirement: Reverts to [Save] with leading: null and enabled onPressed
        final revertedSaveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(revertedSaveBtn.onPressed, isNotNull);
        expect(revertedSaveBtn.leading, isNull);
        expect(
          find.descendant(
            of: saveBtnFinder,
            matching: find.byType(LyraSpinner),
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: saveBtnFinder, matching: find.text('Save')),
          findsOneWidget,
        );

        // 4. Tap Save again to open confirmation dialog
        await tester.tap(saveBtnFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
        expect(
          find.descendant(
            of: saveBtnFinder,
            matching: find.byType(LyraSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: saveBtnFinder, matching: find.text('Saving...')),
          findsOneWidget,
        );

        // 5. Confirm dialog
        final confirmBtnFinder = find
            .byKey(const Key('diff_dialog_confirm_button'))
            .first;
        expect(confirmBtnFinder, findsOneWidget);
        await tester.tap(confirmBtnFinder);

        // Advance 1 frame for dialog pop & start save
        await tester.pump();

        // Requirement: _isConfirming resets, _isSaving = true is set, preserving [LyraSpinner] Saving... continuously
        expect(
          find.descendant(
            of: saveBtnFinder,
            matching: find.byType(LyraSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: saveBtnFinder, matching: find.text('Saving...')),
          findsOneWidget,
        );

        // Advance 200ms (within minFeedbackDuration of 350ms)
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.descendant(
            of: saveBtnFinder,
            matching: find.byType(LyraSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: saveBtnFinder, matching: find.text('Saving...')),
          findsOneWidget,
        );

        // 6. Complete save and let minFeedbackDuration pass
        service.updateTrackCompleter!.complete(
          track.copyWith(title: 'Testing Spinner on Confirm'),
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();

        // Save finishes and edit mode cleanly closes
        expect(find.byType(LyraSpinner), findsNothing);
        expect(find.text('Saving...'), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);
      },
    );

    testWidgets(
      'Commit 4: Save button is disabled when clean and enabled when dirty (and disabled upon revert)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = CoreMusicService(bridge: _createInspectorStubBridge());
        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // 1. Enter edit mode
        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        final saveBtnFinder = find.byWidgetPredicate(
          (w) => w is LyraButton && w.key == const Key('inspector_save_button'),
        );
        expect(saveBtnFinder, findsOneWidget);

        // Clean initial form -> Save button must be disabled
        var saveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(saveBtn.onPressed, isNull);

        // 2. Modify title -> dirty -> Save button must be enabled
        final titleInput = find
            .byKey(const Key('inspector_edit_title_input'))
            .first;
        await tester.enterText(titleInput, 'Hotel California Modified');
        await tester.pumpAndSettle();

        saveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(saveBtn.onPressed, isNotNull);

        // 3. Revert title back to original -> clean -> Save button must be disabled again
        await tester.enterText(titleInput, track.title ?? '');
        await tester.pumpAndSettle();

        saveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(saveBtn.onPressed, isNull);

        // 4. Modify artist -> dirty -> Save button enabled
        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.enterText(artistInput, 'Different Artist');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('inspector_add_artist_button')).first,
        );
        await tester.pumpAndSettle();

        saveBtn = tester.widget<LyraButton>(saveBtnFinder);
        expect(saveBtn.onPressed, isNotNull);

        // 5. Cancel editing -> discards immediately without modal
        await tester.tap(
          find.byKey(const Key('inspector_cancel_button')).first,
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
        expect(find.widgetWithText(LyraButton, 'Edit'), findsOneWidget);
      },
    );

    testWidgets(
      'Commit 4: Active audio switching safely handles failure with error banner and resets loading',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _ControllableInspectorLoadingMusicService();
        service.failSwitchAudio = true;

        final tracks = await service.getTracks();
        final track = tracks.firstWhere((t) => t.id == 'trk-001');

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: track, musicService: service),
        );
        await tester.pumpAndSettle();

        // Find versions list and tap non-active version to show "Set as Active Audio" button
        final alternateVersionFinder = find.text('24-bit/192kHz');
        if (alternateVersionFinder.evaluate().isNotEmpty) {
          await tester.tap(alternateVersionFinder.first);
          await tester.pumpAndSettle();
        }

        final switchBtnFinder = find.widgetWithText(
          LyraButton,
          'Set as Active Audio',
        );
        if (switchBtnFinder.evaluate().isNotEmpty) {
          await tester.tap(switchBtnFinder.first);
          await tester.pumpAndSettle();

          // Error banner must be displayed
          expect(
            find.byKey(const Key('inspector_switch_audio_error_banner')),
            findsOneWidget,
          );
          expect(
            find.textContaining('Hardware I/O error switching audio stream'),
            findsWidgets,
          );

          // Button must be re-enabled and not stuck in loading
          final reloadedBtn = tester.widget<LyraButton>(switchBtnFinder);
          expect(reloadedBtn.onPressed, isNotNull);
        }
      },
    );

    testWidgets(
      'Track summary thumbnail renders LyraCoverImage and reloads when albumTitle changes',
      (tester) async {
        int coverLoadCalls = 0;
        final service = _CoverCountingMusicService(
          onGetTrackCover: (_) {
            coverLoadCalls++;
            return null;
          },
        );
        const trackWithAlbum = Track(
          id: 'trk-thumb-1',
          pcmHash: 'pcm-thumb-1',
          title: 'Thumb Song',
          albumTitle: 'Album A',
        );
        const trackClearedAlbum = Track(
          id: 'trk-thumb-1',
          pcmHash: 'pcm-thumb-1',
          title: 'Thumb Song',
          albumTitle: null,
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: trackWithAlbum,
            musicService: service,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('inspector_track_thumbnail_trk-thumb-1')),
          findsOneWidget,
        );
        expect(coverLoadCalls, 1);

        // Rebuild with cleared albumTitle -> LyraCoverImage must reload cover
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: trackClearedAlbum,
            musicService: service,
          ),
        );
        await tester.pumpAndSettle();

        expect(coverLoadCalls, 2);
      },
    );

    testWidgets(
      'Inspector summary hides Unknown Album when track has no album',
      (tester) async {
        const trackWithoutAlbum = Track(
          id: 'trk-no-album',
          pcmHash: 'pcm-no-album',
          title: 'Solo Single',
          artistName: 'Jane Doe',
          albumTitle: null,
        );

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(track: trackWithoutAlbum),
        );
        await tester.pumpAndSettle();

        expect(find.text('Jane Doe'), findsOneWidget);
        expect(find.textContaining('Unknown Album'), findsNothing);
        expect(find.textContaining('•'), findsNothing);
      },
    );

    testWidgets(
      'validates, updates, and clears optional disc number via updateTrackAlbum',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _RecordingTrackAlbumMusicService();
        Track currentTrack = const Track(
          id: 'trk-disc-edit',
          title: 'Goldberg Aria',
          albumTitle: 'Goldberg Box',
          trackNumber: 1,
          discNumber: 2,
        );
        Track? lastUpdated;

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (context, setHostState) => _buildAudioInspectorTestWidget(
              track: currentTrack,
              albumId: 'alb-goldberg',
              musicService: service,
              onTrackUpdated: (t) {
                lastUpdated = t;
                setHostState(() => currentTrack = t);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Edit').first);
        await tester.pumpAndSettle();

        final discFinder = find.byKey(
          const Key('inspector_edit_disc_number_input'),
        );
        expect(discFinder, findsAtLeastNWidgets(1));
        expect(
          tester.widget<LyraInput>(discFinder.first).controller?.text,
          '2',
        );

        // Reject invalid disc number (< 1) without opening confirmation dialog.
        await tester.enterText(discFinder.first, '0');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(LyraButton, 'Save').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          find.byKey(const Key('inspector_edit_disc_number_error')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('metadata_diff_dialog')), findsNothing);
        expect(service.calls, isEmpty);

        // Save valid positive disc number.
        await tester.enterText(discFinder.first, '3');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(LyraButton, 'Save').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
        await tester.tap(
          find.widgetWithText(LyraButton, 'Confirm & Save').first,
        );
        await tester.pumpAndSettle();

        expect(service.calls.length, 1);
        expect(service.calls.last, (
          trackId: 'trk-disc-edit',
          albumId: 'alb-goldberg',
          position: null,
          discNumber: 3,
          clearDiscNumber: false,
        ));
        expect(lastUpdated?.discNumber, 3);

        // Clear disc number to blank -> calls updateTrackAlbum with clearDiscNumber: true.
        await tester.tap(find.widgetWithText(LyraButton, 'Edit').first);
        await tester.pumpAndSettle();
        await tester.enterText(discFinder.first, '');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(LyraButton, 'Save').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(
          find.widgetWithText(LyraButton, 'Confirm & Save').first,
        );
        await tester.pumpAndSettle();

        expect(service.calls.length, 2);
        expect(service.calls.last, (
          trackId: 'trk-disc-edit',
          albumId: 'alb-goldberg',
          position: null,
          discNumber: null,
          clearDiscNumber: true,
        ));
        expect(lastUpdated?.discNumber, isNull);
      },
    );

    testWidgets(
      're-syncs discNumber when saving trackNumber change and updateTrack returns null discNumber',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _RecordingTrackAlbumMusicService(
          onUpdateTrack: (t) => t.copyWith(clearDiscNumber: true),
        );
        const initialTrack = Track(
          id: 'trk-disc-keep',
          title: 'Goldberg Aria',
          albumTitle: 'Goldberg Box',
          trackNumber: 1,
          discNumber: 2,
        );
        Track? lastUpdated;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: initialTrack,
            albumId: 'alb-goldberg',
            musicService: service,
            onTrackUpdated: (t) => lastUpdated = t,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Edit').first);
        await tester.pumpAndSettle();

        final trackNumFinder = find.byKey(
          const Key('inspector_edit_track_number_input'),
        );
        expect(trackNumFinder, findsAtLeastNWidgets(1));
        await tester.enterText(trackNumFinder.first, '4');
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Save').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
        await tester.tap(
          find.widgetWithText(LyraButton, 'Confirm & Save').first,
        );
        await tester.pumpAndSettle();

        expect(service.syncAlbumRelationFlags, [false]);
        expect(service.calls.length, 1);
        expect(service.calls.last, (
          trackId: 'trk-disc-keep',
          albumId: 'alb-goldberg',
          position: 4,
          discNumber: 2,
          clearDiscNumber: false,
        ));
        expect(lastUpdated?.trackNumber, 4);
        expect(lastUpdated?.discNumber, 2);
      },
    );

    testWidgets(
      'reports target albumId via onTrackUpdatedForAlbum and preserves secondary trackNumber on disc edit',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _RecordingTrackAlbumMusicService(
          onUpdateTrack: (t) => t.copyWith(trackNumber: 1, discNumber: 1),
        );
        const secondaryTrack = Track(
          id: 'trk-multi-album',
          title: 'Shared Track',
          albumTitle: 'Primary Album',
          trackNumber: 7,
          discNumber: 2,
        );
        Track? callbackTrack;
        String? callbackAlbumId;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: secondaryTrack,
            albumId: 'alb-secondary',
            musicService: service,
            onTrackUpdatedForAlbum: (t, albumId) {
              callbackTrack = t;
              callbackAlbumId = albumId;
            },
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Edit').first);
        await tester.pumpAndSettle();

        final discFinder = find.byKey(
          const Key('inspector_edit_disc_number_input'),
        );
        expect(discFinder, findsAtLeastNWidgets(1));
        await tester.enterText(discFinder.first, '3');
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Save').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
        await tester.tap(
          find.widgetWithText(LyraButton, 'Confirm & Save').first,
        );
        await tester.pumpAndSettle();

        expect(service.syncAlbumRelationFlags, [false]);
        expect(service.calls.length, 1);
        expect(service.calls.last, (
          trackId: 'trk-multi-album',
          albumId: 'alb-secondary',
          position: null,
          discNumber: 3,
          clearDiscNumber: false,
        ));
        expect(callbackAlbumId, 'alb-secondary');
        expect(callbackTrack?.trackNumber, 7);
        expect(callbackTrack?.discNumber, 3);
      },
    );

    testWidgets(
      'passes targeted secondary album and prior position when clearing trackNumber to blank',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = _RecordingTrackAlbumMusicService(
          onUpdateTrack: (t) => t.copyWith(trackNumber: 1, discNumber: 1),
        );
        const secondaryTrack = Track(
          id: 'trk-multi-clear',
          title: 'Shared Track',
          albumTitle: 'Primary Album',
          trackNumber: 7,
          discNumber: 2,
        );
        Track? callbackTrack;
        String? callbackAlbumId;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: secondaryTrack,
            albumId: 'alb-secondary',
            musicService: service,
            onTrackUpdatedForAlbum: (t, albumId) {
              callbackTrack = t;
              callbackAlbumId = albumId;
            },
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Edit').first);
        await tester.pumpAndSettle();

        final trackNumFinder = find.byKey(
          const Key('inspector_edit_track_number_input'),
        );
        expect(trackNumFinder, findsAtLeastNWidgets(1));
        await tester.enterText(trackNumFinder.first, '');
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Save').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('metadata_diff_dialog')), findsOneWidget);
        await tester.tap(
          find.widgetWithText(LyraButton, 'Confirm & Save').first,
        );
        await tester.pumpAndSettle();

        expect(service.updateTrackCalls.length, 1);
        final call = service.updateTrackCalls.single;
        expect(call.syncAlbumRelation, isTrue);
        expect(call.targetAlbumId, 'alb-secondary');
        expect(call.previousTrackNumber, 7);
        expect(call.previousDiscNumber, 2);
        expect(call.track.trackNumber, isNull);
        expect(call.track.discNumber, 2);
        expect(callbackAlbumId, 'alb-secondary');
        expect(callbackTrack?.trackNumber, isNull);
        expect(callbackTrack?.discNumber, 2);
      },
    );

    testWidgets(
      'catalogRevision change during editing refreshes autocomplete artists and aliases',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bridge = _createInspectorStubBridge();
        addTearDown(bridge.dispose);
        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);
        final track = (await service.getTracks()).first;
        final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeNotifier.dispose);

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            themeNotifier: themeNotifier,
            catalogRevision: 0,
          ),
        );
        await tester.pumpAndSettle();

        // Enter edit mode (seeds initial autocomplete suggestions)
        await tester.tap(find.byKey(const Key('inspector_edit_button')).first);
        await tester.pumpAndSettle();

        // Mutate catalog externally while inspector stays in edit mode
        final mergedArtist = await service.createArtist(name: 'Sora Amamiya');
        await service.addArtistAlias(
          artistId: mergedArtist.id,
          aliasName: 'Ten-chan',
          source: 'manual',
        );

        // Bump catalogRevision -> must re-fetch autocomplete candidates
        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            themeNotifier: themeNotifier,
            catalogRevision: 1,
          ),
        );
        await tester.pumpAndSettle();

        final artistInput = find
            .byKey(const Key('inspector_edit_artist_input'))
            .first;
        await tester.ensureVisible(artistInput);
        await tester.tap(artistInput);
        await tester.pumpAndSettle();
        await tester.enterText(artistInput, 'Ten-chan');
        await tester.pumpAndSettle();

        expect(
          find.byKey(
            Key('inspector_artist_alias_option_${mergedArtist.id}_Ten-chan'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'NowPlayingView forwards catalogRevision to embedded AudioInspectorContent',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final bridge = _createInspectorStubBridge();
        addTearDown(bridge.dispose);
        final service = CoreMusicService(bridge: bridge);
        addTearDown(service.dispose);
        final track = (await service.getTracks()).first;
        final playback = PlaybackQueueController(bridge: bridge);
        addTearDown(playback.dispose);
        final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeNotifier.dispose);

        Widget buildNowPlaying(int revision) {
          final tokens = LyraThemeTokens.dark();
          return ShadApp(
            home: ShadTheme(
              data: ShadThemeData(
                brightness: Brightness.dark,
                colorScheme: const ShadZincColorScheme.dark(),
              ),
              child: LyraDesignSystemScope(
                factory: const ShadcnFactory(),
                tokens: tokens,
                themeModeNotifier: themeNotifier,
                child: Scaffold(
                  body: NowPlayingView(
                    track: track,
                    playbackController: playback,
                    musicService: service,
                    onCollapse: () {},
                    initialTabIndex: 2,
                    catalogRevision: revision,
                  ),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildNowPlaying(3));
        await tester.pumpAndSettle();

        final inspectorBefore = tester.widget<AudioInspectorContent>(
          find.byType(AudioInspectorContent),
        );
        expect(inspectorBefore.catalogRevision, equals(3));

        await tester.pumpWidget(buildNowPlaying(7));
        await tester.pumpAndSettle();

        final inspectorAfter = tester.widget<AudioInspectorContent>(
          find.byType(AudioInspectorContent),
        );
        expect(inspectorAfter.catalogRevision, equals(7));
      },
    );

    testWidgets(
      'PartialTrackUpdateException reconciles persistedTrack, artists callback, and error banner',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const track = Track(
          id: 'trk-001',
          title: 'Hotel California',
          artistName: 'The Eagles',
        );
        final persisted = track.copyWith(title: 'Partially Persisted Title');
        final service = _PartialFailureTrackUpdateMusicService(
          persistedTrack: persisted,
          artistsSynced: true,
        );
        addTearDown(service.dispose);
        final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeNotifier.dispose);

        Track? updatedTrackCallback;
        int artistsUpdatedCalls = 0;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            themeNotifier: themeNotifier,
            onTrackUpdated: (t) => updatedTrackCallback = t,
            onTrackArtistsUpdated: () => artistsUpdatedCalls++,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Partially Persisted Title',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        expect(updatedTrackCallback?.title, 'Partially Persisted Title');
        expect(artistsUpdatedCalls, 1);
        final errorBanner = find.byKey(
          const Key('inspector_save_error_banner'),
        );
        expect(errorBanner, findsOneWidget);
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining(
              'Track metadata saved, but updating relations failed',
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining('AddTrackAlbum failed'),
          ),
          findsOneWidget,
        );
        // Must remain in edit mode so the user can retry.
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is LyraButton && w.key == const Key('inspector_save_button'),
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is LyraInput &&
                w.key == const Key('inspector_edit_title_input'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'PartialTrackUpdateException with artistsSynced false skips artist callback while reconciling persistedTrack',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const track = Track(
          id: 'trk-002',
          title: 'Initial Title',
          artistName: 'Initial Artist',
        );
        final persisted = track.copyWith(title: 'Persisted Without Artists');
        final service = _PartialFailureTrackUpdateMusicService(
          persistedTrack: persisted,
          artistsSynced: false,
        );
        addTearDown(service.dispose);
        final themeNotifier = ValueNotifier<ThemeMode>(ThemeMode.dark);
        addTearDown(themeNotifier.dispose);

        Track? updatedTrackCallback;
        int artistsUpdatedCalls = 0;

        await tester.pumpWidget(
          _buildAudioInspectorTestWidget(
            track: track,
            musicService: service,
            themeNotifier: themeNotifier,
            onTrackUpdated: (t) => updatedTrackCallback = t,
            onTrackArtistsUpdated: () => artistsUpdatedCalls++,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(LyraButton, 'Edit'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('inspector_edit_title_input')).first,
          'Persisted Without Artists',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('inspector_save_button')).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.widgetWithText(LyraButton, 'Confirm & Save'));
        await tester.pumpAndSettle();

        expect(updatedTrackCallback?.title, 'Persisted Without Artists');
        expect(artistsUpdatedCalls, 0);
        final errorBanner = find.byKey(
          const Key('inspector_save_error_banner'),
        );
        expect(errorBanner, findsOneWidget);
        expect(
          find.descendant(
            of: errorBanner,
            matching: find.textContaining('AddTrackAlbum failed'),
          ),
          findsOneWidget,
        );
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is LyraButton && w.key == const Key('inspector_save_button'),
          ),
          findsOneWidget,
        );
      },
    );
  });
}

class _RecordingTrackAlbumMusicService extends CoreMusicService {
  final Track Function(Track track)? onUpdateTrack;
  final List<bool> syncAlbumRelationFlags = [];
  final List<
    ({
      Track track,
      bool syncAlbumRelation,
      String? targetAlbumId,
      int? previousTrackNumber,
      int? previousDiscNumber,
    })
  >
  updateTrackCalls = [];
  final List<
    ({
      String trackId,
      String albumId,
      int? position,
      int? discNumber,
      bool clearDiscNumber,
    })
  >
  calls = [];

  _RecordingTrackAlbumMusicService({this.onUpdateTrack})
    : super(bridge: _createInspectorStubBridge());

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async {
    syncAlbumRelationFlags.add(syncAlbumRelation);
    updateTrackCalls.add((
      track: track,
      syncAlbumRelation: syncAlbumRelation,
      targetAlbumId: targetAlbumId,
      previousTrackNumber: previousTrackNumber,
      previousDiscNumber: previousDiscNumber,
    ));
    return onUpdateTrack?.call(track) ?? track;
  }

  @override
  Future<void> updateTrackAlbum(
    String trackId,
    String albumId, {
    int? position,
    int? discNumber,
    bool clearDiscNumber = false,
  }) async {
    calls.add((
      trackId: trackId,
      albumId: albumId,
      position: position,
      discNumber: discNumber,
      clearDiscNumber: clearDiscNumber,
    ));
  }
}

class _CoverCountingMusicService extends CoreMusicService {
  final ImageAsset? Function(String trackId) onGetTrackCover;

  _CoverCountingMusicService({required this.onGetTrackCover})
    : super(bridge: _createInspectorStubBridge());

  @override
  Future<ImageAsset?> getTrackCover(String trackId) async {
    return onGetTrackCover(trackId);
  }
}

class _ControllableInspectorLoadingMusicService extends CoreMusicService {
  _ControllableInspectorLoadingMusicService() : super(bridge: _createInspectorStubBridge());
  Completer<Track>? updateTrackCompleter;
  Completer<void>? switchAudioCompleter;
  int switchAudioCallCount = 0;
  bool failUpdateTrack = false;
  bool failSwitchAudio = false;
  final Map<String, Completer<Track>> updateTrackCompleters = {};
  final Map<String, List<Audio>> customAudioVersions = {};
  final Map<String, Audio> customAudioDetails = {};

  @override
  Future<Audio?> getAudioDetails(String pcmHash) async {
    if (customAudioDetails.containsKey(pcmHash)) {
      return customAudioDetails[pcmHash];
    }
    return super.getAudioDetails(pcmHash);
  }

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) async {
    if (customAudioVersions.containsKey(pcmHash)) {
      return customAudioVersions[pcmHash]!;
    }
    return super.getAudioVersions(pcmHash);
  }

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async {
    if (failUpdateTrack) {
      throw Exception('Database update failed');
    }
    if (updateTrackCompleters.containsKey(track.id)) {
      return updateTrackCompleters[track.id]!.future;
    }
    if (updateTrackCompleter != null) {
      return updateTrackCompleter!.future;
    }
    return super.updateTrack(
      track,
      clearWork: clearWork,
      syncAlbumRelation: syncAlbumRelation,
      syncArtistRelation: syncArtistRelation,
      targetAlbumId: targetAlbumId,
      previousTrackNumber: previousTrackNumber,
      previousDiscNumber: previousDiscNumber,
    );
  }

  @override
  Future<void> switchTrackAudio(String trackId, String newPcmHash) async {
    switchAudioCallCount++;
    if (failSwitchAudio) {
      throw Exception('Hardware I/O error switching audio stream');
    }
    if (switchAudioCompleter != null) {
      await switchAudioCompleter!.future;
    }
    return super.switchTrackAudio(trackId, newPcmHash);
  }
}

class _DelayedAudioVersionsMusicService extends CoreMusicService {
  final Completer<List<Audio>> versionsCompleter;

  _DelayedAudioVersionsMusicService(this.versionsCompleter)
    : super(bridge: _createInspectorStubBridge());

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) =>
      versionsCompleter.future;
}

class _ControllableVersionMusicService extends CoreMusicService {
  final List<Audio> versions;
  final Map<String, Completer<SourceData?>> sourceCompleters = {};

  _ControllableVersionMusicService(this.versions)
    : super(bridge: _createInspectorStubBridge());

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) async => versions;

  @override
  Future<SourceData?> getSourceData(String fileHash) {
    if (sourceCompleters.containsKey(fileHash)) {
      return sourceCompleters[fileHash]!.future;
    }
    return super.getSourceData(fileHash);
  }
}

class _DomainTopologyMockMusicService extends CoreMusicService {
  final List<Audio> versions;
  final void Function(String hash) onGetAsset;
  final void Function(String hash) onGetAudioDetails;
  final Audio masterAudio;

  _DomainTopologyMockMusicService({
    required this.versions,
    required this.onGetAsset,
    required this.onGetAudioDetails,
    required this.masterAudio,
  }) : super(bridge: _createInspectorStubBridge());

  @override
  Future<List<Audio>> getAudioVersions(String pcmHash) async => versions;

  @override
  Future<Audio?> getAudioDetails(String pcmHash) async {
    onGetAudioDetails(pcmHash);
    if (pcmHash == masterAudio.pcmHash) {
      return masterAudio;
    }
    for (final v in versions) {
      if (v.pcmHash == pcmHash) return v;
    }
    return null;
  }

  @override
  Future<Asset?> getAsset(String fileHash) async {
    onGetAsset(fileHash);
    if (masterAudio.assets.isNotEmpty &&
        masterAudio.assets.first.fileHash == fileHash) {
      return masterAudio.assets.first;
    }
    return super.getAsset(fileHash);
  }
}

/// Lightweight MusicService stub for testing [PartialTrackUpdateException]
/// reconciliation without depending on [StubLyraBridge].
class _PartialFailureTrackUpdateMusicService implements MusicService {
  final Track persistedTrack;
  final bool artistsSynced;
  final ValueNotifier<int> _coverRevision = ValueNotifier<int>(0);

  _PartialFailureTrackUpdateMusicService({
    required this.persistedTrack,
    required this.artistsSynced,
  });

  void dispose() => _coverRevision.dispose();

  @override
  ValueNotifier<int> get coverRevision => _coverRevision;

  @override
  Future<List<Artist>> getArtists({String? query}) async => const [];

  @override
  Future<List<Album>> getAlbums({String? query}) async => const [];

  @override
  Future<List<Work>> getWorks({String? query}) async => const [];

  @override
  Future<List<Tag>> getTags() async => const [];

  @override
  Future<List<Tag>> getEntityTags(
    String entityId, {
    String? entityType,
  }) async => const [];

  @override
  Future<ImageAsset?> getTrackCover(String trackId) async => null;

  @override
  Future<List<ImageAsset>> getEntityImages(
    String entityId, {
    String? role,
  }) async => const [];

  @override
  Future<WaveformData> getWaveform(
    String trackIdOrPcmHash, {
    int points = 120,
  }) async => WaveformData(pcmHash: trackIdOrPcmHash, points: const []);

  @override
  Future<Track> updateTrack(
    Track track, {
    bool clearWork = false,
    bool syncAlbumRelation = true,
    bool syncArtistRelation = true,
    String? targetAlbumId,
    int? previousTrackNumber,
    int? previousDiscNumber,
  }) async {
    throw PartialTrackUpdateException(
      persistedTrack: persistedTrack,
      artistsSynced: artistsSynced,
      cause: Exception('AddTrackAlbum failed'),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('getTrackAudioVersions') ||
        name.contains('getTrackAlbums')) {
      return Future.value(const <Never>[]);
    }
    if (name.contains('getAudio') ||
        name.contains('getAsset') ||
        name.contains('getTrackLyrics')) {
      return Future.value(null);
    }
    return super.noSuchMethod(invocation);
  }
}

StubLyraBridge _createInspectorStubBridge() {
  const trk1Pcm =
      '7f83b1657ff1fc53b92dc18148a1d65dfc2d4b1fa3d677284addd200126d9069';
  const trk1CdPcm =
      '7f83b16500000000000000000000000000000000000000000000000000004416';
  const trk1VinylPcm =
      '7f83b16500000000000000000000000000000000000000000000000000019224';
  const trk1Mp3Pcm =
      '7f83b16500000000000000000000000000000000000000000000000000000320';
  const trk1CdFile =
      'cda1b2c3d4e5f60718293a4b5c6d7e8f0123456789abcdef0123456789abcdef';
  const trk1VinylFile =
      '9f8e7d6c5b4a39281701f2e3d4c5b6a70123456789abcdef0123456789abcdef';
  const trk1Mp3File =
      'b5a2c3d4e5f60718293a4b5c6d7e8f000123456789abcdef0123456789abcdef';
  const trk2Pcm =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

  final tracks = <Map<String, dynamic>>[
    {
      'id': 'trk-001',
      'pcm_hash': trk1Pcm,
      'work_id': 'wrk-003',
      'title': 'Hotel California (Live on MTV 1994)',
      'recording_year': 1994,
      'recording_month': 4,
      'recording_day': 25,
      'recording_location': 'Warner Bros. Studios, Burbank',
      'duration': 432000,
      'isrc': 'USPR37600010',
      'iswc': 'T-070.789.012-3',
      'musicbrainz_id': '7203e05a-8b83-4903-b09e-7bd048a1c93a',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 6,
      'disc_number': 1,
      'genre': 'Classic Rock',
      'artist_name': 'Eagles',
      'album_title': 'Hell Freezes Over',
      'verified': true,
    },
    {
      'id': 'trk-002',
      'pcm_hash': trk2Pcm,
      'work_id': 'wrk-002',
      'title': 'So What',
      'recording_year': 1959,
      'recording_month': 3,
      'recording_day': 2,
      'recording_location': 'Columbia 30th Street Studio, NYC',
      'duration': 562000,
      'isrc': 'USSM15900001',
      'iswc': 'T-070.123.456-7',
      'musicbrainz_id': '8d264585-e11a-4c28-bb8e-b8d910b8cf89',
      'ytm_id': null,
      'spotify_id': null,
      'track_number': 1,
      'disc_number': 1,
      'genre': 'Modal Jazz',
      'artist_name': 'Miles Davis',
      'album_title': 'Kind of Blue',
      'verified': true,
    },
  ];

  final artists = <Map<String, dynamic>>[
    {
      'id': 'art-001',
      'name': 'Miles Davis',
      'role': 'Composer / Trumpet',
      'created_at': '2026-01-05T00:00:00.000Z',
    },
    {
      'id': 'art-002',
      'name': 'Eagles',
      'role': 'Rock Band',
      'created_at': '2026-01-08T00:00:00.000Z',
    },
  ];

  final albums = <Map<String, dynamic>>[
    {
      'id': 'alb-001',
      'title': 'Kind of Blue',
      'artist_name': 'Miles Davis',
      'release_year': 1959,
      'total_tracks': 5,
      'cover_art_hash': 'img-hash-001',
      'cover_color': '#1E3A8A',
      'format': 'FLAC 24/192',
      'created_at': '2026-01-05T00:00:00.000Z',
    },
    {
      'id': 'alb-002',
      'title': 'Hell Freezes Over',
      'artist_name': 'Eagles',
      'release_year': 1994,
      'total_tracks': 15,
      'cover_art_hash': 'img-hash-002',
      'cover_color': '#78350F',
      'format': 'FLAC 24/96',
      'created_at': '2026-01-08T00:00:00.000Z',
    },
  ];

  final works = <Map<String, dynamic>>[
    {
      'id': 'wrk-002',
      'title': 'So What',
      'composer': 'Miles Davis',
      'composition_start_year': 1959,
      'composition_end_year': 1959,
      'composition_date_text': '1959',
      'iswc': 'T-070.123.456-7',
    },
    {
      'id': 'wrk-003',
      'title': 'Hotel California',
      'composer': 'Don Felder, Don Henley, Glenn Frey',
      'lyricist': 'Don Henley, Glenn Frey',
      'composition_start_year': 1976,
      'composition_end_year': 1976,
      'composition_date_text': '1976',
      'iswc': 'T-070.789.012-3',
    },
  ];

  final tags = <Map<String, dynamic>>[
    {
      'id': 'tag-001',
      'name': 'Audiophile',
      'category': 'quality',
      'created_at': '2026-01-03T00:00:00.000Z',
    },
    {
      'id': 'tag-005',
      'name': 'Live Recording',
      'category': 'type',
      'created_at': '2026-01-11T00:00:00.000Z',
    },
    {
      'id': 'tag-006',
      'name': 'Reference Master',
      'category': 'quality',
      'created_at': '2026-01-14T00:00:00.000Z',
    },
  ];

  final entityTags = <String, List<String>>{
    'trk-001': ['tag-001', 'tag-005', 'tag-006'],
  };

  final trackArtists = <String, List<Map<String, dynamic>>>{
    'trk-001': [
      {'artist_id': 'art-002', 'name': 'Eagles', 'role': 'main', 'position': 0},
    ],
    'trk-002': [
      {
        'artist_id': 'art-001',
        'name': 'Miles Davis',
        'role': 'main',
        'position': 0,
      },
    ],
  };

  final trackAlbums = <String, List<Map<String, dynamic>>>{
    'trk-001': [
      {'album_id': 'alb-002', 'position': 6, 'disc_number': 1},
    ],
    'trk-002': [
      {'album_id': 'alb-001', 'position': 1, 'disc_number': 1},
    ],
  };

  final aliases = <Map<String, dynamic>>[];

  final assets = <Map<String, dynamic>>[
    {
      'file_hash': trk1Pcm,
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 156824912,
      'created_at': '2026-01-15T10:30:00.000Z',
      'verified': true,
    },
    {
      'file_hash': trk1CdFile,
      'mime_type': 'audio/wav',
      'asset_type': 'audio',
      'file_size': 76200000,
      'created_at': '2026-01-20T11:15:00.000Z',
      'verified': true,
    },
    {
      'file_hash': trk1VinylFile,
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 312000000,
      'created_at': '2026-01-25T14:00:00.000Z',
      'verified': true,
    },
    {
      'file_hash': trk1Mp3File,
      'mime_type': 'audio/mpeg',
      'asset_type': 'audio',
      'file_size': 17280000,
      'created_at': '2026-01-28T16:00:00.000Z',
      'verified': true,
    },
    {
      'file_hash': trk2Pcm,
      'mime_type': 'audio/flac',
      'asset_type': 'audio',
      'file_size': 382910400,
      'created_at': '2026-01-16T14:20:00.000Z',
      'verified': true,
    },
    {
      'file_hash': 'img-hash-001',
      'mime_type': 'image/jpeg',
      'asset_type': 'image',
      'file_size': 4200000,
      'created_at': '2026-01-15T10:30:00.000Z',
      'verified': true,
    },
  ];

  final audios = <Map<String, dynamic>>[
    {
      'pcm_hash': trk1Pcm,
      'parent_hash': '',
      'quality_score': 99,
      'bit_depth': 24,
      'sample_rate': 96000,
      'channels': 2,
      'duration': 432.0,
      'integrated_loudness': -14.2,
      'true_peak': -0.5,
    },
    {
      'pcm_hash': trk1CdPcm,
      'parent_hash': trk1Pcm,
      'quality_score': 92,
      'bit_depth': 16,
      'sample_rate': 44100,
      'channels': 2,
      'duration': 432.0,
      'integrated_loudness': -14.0,
      'true_peak': -0.1,
    },
    {
      'pcm_hash': trk1VinylPcm,
      'parent_hash': trk1Pcm,
      'quality_score': 98,
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'duration': 432.1,
      'integrated_loudness': -16.5,
      'true_peak': -1.1,
    },
    {
      'pcm_hash': trk1Mp3Pcm,
      'parent_hash': trk1Pcm,
      'quality_score': 78,
      'bit_depth': 16,
      'sample_rate': 44100,
      'channels': 2,
      'duration': 432.0,
      'integrated_loudness': -13.8,
      'true_peak': -0.2,
    },
    {
      'pcm_hash': trk2Pcm,
      'parent_hash': '',
      'quality_score': 98,
      'bit_depth': 24,
      'sample_rate': 192000,
      'channels': 2,
      'duration': 562.0,
      'integrated_loudness': -18.5,
      'true_peak': -1.2,
    },
  ];

  final audioAssetLinks = <String, List<String>>{
    trk1Pcm: [trk1Pcm],
    trk1CdPcm: [trk1CdFile],
    trk1VinylPcm: [trk1VinylFile],
    trk1Mp3Pcm: [trk1Mp3File],
    trk2Pcm: [trk2Pcm],
  };

  final images = <Map<String, dynamic>>[
    {
      'image_hash': 'img-meta-001',
      'file_hash': 'img-hash-001',
      'width': 3000,
      'height': 3000,
      'dominant_color': '#1E3A8A',
      'role': 'front',
      'mime_type': 'image/jpeg',
      'file_size': 4200000,
      'color_format': '24-bit RGB',
    },
  ];

  final sourceDataByAsset = <String, Map<String, dynamic>>{
    trk1Pcm: {
      'id': 'src-001',
      'file_hash': trk1Pcm,
      'source_type': 'cd_rip',
      'original_path':
          '/Volumes/MasterAudio/Eagles/HellFreezesOver/01_Hotel_California.flac',
      'created_at': '2026-01-15T10:30:00.000Z',
      'note':
          'EAC Secure Mode (v1.6), AccurateRip confidence 28/28, Plextor Premium II',
    },
    trk1CdFile: {
      'id': 'src-001-cd',
      'file_hash': trk1CdFile,
      'source_type': 'cd_rip',
      'original_path':
          '/Volumes/RedbookCD/Eagles/HellFreezesOver_CD/01_HotelCalifornia.wav',
      'created_at': '2026-01-20T11:15:00.000Z',
      'note':
          'EAC Secure Mode (v1.6) AccurateRip confidence 28/28, Plextor Premium II CD-DA',
    },
    trk1VinylFile: {
      'id': 'src-001-vinyl',
      'file_hash': trk1VinylFile,
      'source_type': 'vinyl_rip',
      'original_path':
          '/Volumes/VinylRip/Eagles/HellFreezesOver_LP/01_HotelCalifornia.flac',
      'created_at': '2026-01-25T14:00:00.000Z',
      'note':
          'Technics SL-1200G + Audio-Technica ART9XI MC cartridge, RME ADI-2 Pro FS R 192kHz/24bit',
    },
    trk2Pcm: {
      'id': 'src-002',
      'file_hash': trk2Pcm,
      'source_type': 'studio_master',
      'original_path':
          '/Volumes/StudioVault/MilesDavis/KindOfBlue_192k24b/01_SoWhat.flac',
      'created_at': '2026-01-16T14:20:00.000Z',
      'note':
          'Columbia Legacy 192kHz/24bit Transfer from 3-track 1/2" original session tapes',
    },
  };

  var nextId = 1;

  Map<String, dynamic> ok(dynamic data) => {
    'code': 200,
    'status': 'success',
    'data': data,
  };

  Map<String, dynamic> copy(Map<String, dynamic> m) =>
      Map<String, dynamic>.from(m);

  Map<String, dynamic> page(
    List<Map<String, dynamic>> source,
    Map<String, dynamic> params,
    List<String> searchKeys,
  ) {
    final search = (params['search'] ?? '').toString().trim().toLowerCase();
    final filtered = search.isEmpty
        ? source
        : source.where((item) {
            return searchKeys.any(
              (k) => (item[k] ?? '').toString().toLowerCase().contains(search),
            );
          }).toList();
    final offset = (params['offset'] as num?)?.toInt() ?? 0;
    final limit = (params['limit'] as num?)?.toInt() ?? 50;
    final items = filtered.skip(offset).take(limit).map(copy).toList();
    return ok({
      'items': items,
      'total_count': filtered.length,
      'offset': offset,
      'limit': limit,
    });
  }

  Map<String, dynamic> hydrateTrack(Map<String, dynamic> track) {
    final pcm = (track['pcm_hash'] ?? '').toString();
    final audio = audios.where((a) => a['pcm_hash'] == pcm).firstOrNull;
    if (audio == null) return copy(track);
    final linkedHashes = audioAssetLinks[pcm] ?? const <String>[];
    final asset = assets
        .where((a) => linkedHashes.contains(a['file_hash']))
        .firstOrNull;
    final mime = (asset?['mime_type'] ?? '').toString().toLowerCase();
    final format = switch (mime) {
      'audio/flac' => 'FLAC',
      'audio/wav' => 'WAV',
      'audio/mpeg' => 'MP3',
      _ => null,
    };
    return {
      ...track,
      'bit_depth': audio['bit_depth'],
      'sample_rate': audio['sample_rate'],
      'channels': audio['channels'],
      'format': ?format,
    };
  }

  Map<String, dynamic> hydrateAudio(Map<String, dynamic> audio) {
    final pcm = audio['pcm_hash'] as String;
    final linkedHashes = audioAssetLinks[pcm] ?? const <String>[];
    final linkedAssets = assets
        .where((a) => linkedHashes.contains(a['file_hash']))
        .map(copy)
        .toList();
    return {...audio, 'assets': linkedAssets};
  }

  Map<String, dynamic>? findById(List<Map<String, dynamic>> list, String id) =>
      list.where((item) => item['id'] == id).firstOrNull;

  void syncTrackAlbumProjection(String trackId) {
    final track = findById(tracks, trackId);
    if (track == null) return;
    final links = trackAlbums[trackId];
    if (links == null || links.isEmpty) {
      track['album_title'] = null;
      track['track_number'] = null;
      track['disc_number'] = null;
      return;
    }
    final primary = links.first;
    final album = findById(albums, primary['album_id']?.toString() ?? '');
    track['album_title'] = album?['title'];
    track['track_number'] = primary['position'];
    track['disc_number'] = primary['disc_number'];
  }

  final stub = StubLyraBridge.permissive();
  stub.onCommands({
    'ListTracks': (p) => page(
      tracks.map(hydrateTrack).toList(),
      p,
      const ['title', 'artist_name', 'album_title'],
    ),
    'GetTrack': (p) {
      final t = findById(tracks, (p['id'] ?? '').toString());
      if (t == null) {
        throw const LyraBridgeException('Track not found', code: 404);
      }
      return ok(hydrateTrack(t));
    },
    'GetTracksByTitle': (p) {
      final q = (p['title'] ?? '').toString().trim().toLowerCase();
      return ok(
        tracks
            .where((t) => (t['title'] ?? '').toString().toLowerCase().contains(q))
            .map(hydrateTrack)
            .toList(),
      );
    },
    'UpdateTrack': (p) {
      final id = (p['id'] ?? '').toString();
      final t = findById(tracks, id);
      if (t == null) {
        throw LyraBridgeException('Track not found: $id', code: 404);
      }
      for (final key in const [
        'pcm_hash',
        'work_id',
        'title',
        'recording_year',
        'recording_month',
        'recording_day',
        'recording_location',
        'duration',
        'isrc',
        'genre',
        'track_number',
        'disc_number',
        'musicbrainz_id',
        'spotify_id',
        'ytm_id',
      ]) {
        if (p.containsKey(key) && (p[key] != null || key == 'work_id')) {
          t[key] = p[key];
        }
      }
      return ok(hydrateTrack(t));
    },
    'track.get_artists': (p) {
      final trackId = (p['track_id'] ?? '').toString();
      return ok({
        'track_id': trackId,
        'artists': (trackArtists[trackId] ?? const []).map(copy).toList(),
      });
    },
    'track.set_artists': (p) {
      final trackId = (p['track_id'] ?? '').toString();
      final raw = p['artists'] as List? ?? const [];
      final resolved = <Map<String, dynamic>>[];
      for (var i = 0; i < raw.length; i++) {
        final entry = Map<String, dynamic>.from(raw[i] as Map);
        var artistId = (entry['artist_id'] ?? '').toString().trim();
        var name = (entry['name'] ?? '').toString().trim();
        Map<String, dynamic>? artist;
        if (artistId.isNotEmpty) {
          artist = findById(artists, artistId);
        }
        if (artist == null && name.isNotEmpty) {
          artist = artists
              .where(
                (a) =>
                    (a['name'] ?? '').toString().toLowerCase() ==
                    name.toLowerCase(),
              )
              .firstOrNull;
        }
        if (artist == null && name.isNotEmpty) {
          artist = {
            'id': 'art-stub-${nextId++}',
            'name': name,
            'role': 'main',
            'created_at': '2026-01-01T00:00:00.000Z',
          };
          artists.add(artist);
        }
        if (artist != null) {
          resolved.add({
            'artist_id': artist['id'],
            'name': artist['name'],
            'role': (entry['role'] ?? 'main').toString(),
            'position': (entry['position'] as num?)?.toInt() ?? i,
          });
        }
      }
      trackArtists[trackId] = resolved;
      final track = findById(tracks, trackId);
      if (track != null) {
        track['artist_name'] = resolved.isEmpty
            ? null
            : resolved.map((c) => c['name']).join(', ');
      }
      return ok({'track_id': trackId, 'artists': resolved.map(copy).toList()});
    },
    'ListArtists': (p) => page(artists, p, const ['name', 'role']),
    'GetArtist': (p) {
      final a = findById(artists, (p['id'] ?? '').toString());
      if (a == null) {
        throw const LyraBridgeException('Artist not found', code: 404);
      }
      return ok(copy(a));
    },
    'GetArtistsByName': (p) {
      final q = (p['name'] ?? '').toString().trim().toLowerCase();
      return ok(
        artists
            .where((a) => (a['name'] ?? '').toString().toLowerCase().contains(q))
            .map(copy)
            .toList(),
      );
    },
    'CreateArtist': (p) {
      final artist = <String, dynamic>{
        'id': (p['id']?.toString().isNotEmpty == true)
            ? p['id'].toString()
            : 'art-stub-${nextId++}',
        'name': (p['name'] ?? '').toString(),
        'role': p['role'],
        'created_at': '2026-01-01T00:00:00.000Z',
      };
      artists.add(artist);
      return ok(copy(artist));
    },
    'artist.list_aliases': (p) {
      final artistId = (p['artist_id'] ?? '').toString().trim();
      final items = artistId.isEmpty
          ? aliases
          : aliases.where((a) => a['artist_id'] == artistId).toList();
      return ok({'aliases': items.map(copy).toList()});
    },
    'artist.add_alias': (p) {
      final artistId = (p['artist_id'] ?? '').toString();
      final aliasName = (p['alias_name'] ?? '').toString();
      final artist = findById(artists, artistId);
      final alias = <String, dynamic>{
        'id': 'alias-stub-${nextId++}',
        'artist_id': artistId,
        'artist_name': artist?['name'] ?? '',
        'alias_name': aliasName,
        'alias_normalized': aliasName.trim().toLowerCase(),
        'source': (p['source'] ?? 'manual').toString(),
        'created_at': '2026-01-01T00:00:00.000Z',
      };
      aliases.add(alias);
      return ok(copy(alias));
    },
    'ListAlbums': (p) => page(albums, p, const ['title', 'artist_name']),
    'GetAlbum': (p) {
      final a = findById(albums, (p['id'] ?? '').toString());
      if (a == null) {
        throw const LyraBridgeException('Album not found', code: 404);
      }
      return ok(copy(a));
    },
    'GetAlbumsByTitle': (p) {
      final q = (p['title'] ?? '').toString().trim().toLowerCase();
      return ok(
        albums
            .where((a) => (a['title'] ?? '').toString().toLowerCase().contains(q))
            .map(copy)
            .toList(),
      );
    },
    'CreateAlbum': (p) {
      final album = <String, dynamic>{
        'id': (p['id']?.toString().isNotEmpty == true)
            ? p['id'].toString()
            : 'alb-stub-${nextId++}',
        'title': (p['title'] ?? '').toString(),
        'artist_name': p['artist_name'],
        'release_year': p['release_year'],
        'created_at': '2026-01-01T00:00:00.000Z',
      };
      albums.add(album);
      return ok(copy(album));
    },
    'AddTrackAlbum': (p) {
      final trackId = (p['track_id'] ?? '').toString();
      final albumId = (p['album_id'] ?? '').toString();
      final links = trackAlbums.putIfAbsent(trackId, () => []);
      links.removeWhere((l) => l['album_id'] == albumId);
      links.add({
        'album_id': albumId,
        'position': p['position'],
        'disc_number': p['disc_number'],
      });
      syncTrackAlbumProjection(trackId);
      return ok({'track_id': trackId, 'album_id': albumId});
    },
    'UpdateTrackAlbum': (p) {
      final trackId = (p['track_id'] ?? '').toString();
      final albumId = (p['album_id'] ?? '').toString();
      final links = trackAlbums[trackId];
      final existing = links?.where((l) => l['album_id'] == albumId).firstOrNull;
      if (existing == null) {
        throw const LyraBridgeException('Track-Album link not found', code: 404);
      }
      if (p.containsKey('position')) existing['position'] = p['position'];
      if (p.containsKey('disc_number')) {
        existing['disc_number'] = p['disc_number'];
      }
      syncTrackAlbumProjection(trackId);
      return ok({'track_id': trackId, 'album_id': albumId});
    },
    'RemoveTrackAlbum': (p) {
      final trackId = (p['track_id'] ?? '').toString();
      final albumId = (p['album_id'] ?? '').toString();
      if (albumId.isEmpty) {
        trackAlbums.remove(trackId);
      } else {
        trackAlbums[trackId]?.removeWhere((l) => l['album_id'] == albumId);
      }
      syncTrackAlbumProjection(trackId);
      return ok({'track_id': trackId});
    },
    'ListWorks': (p) => page(works, p, const ['title', 'composer', 'iswc']),
    'GetWork': (p) {
      final w = findById(works, (p['id'] ?? '').toString());
      if (w == null) {
        throw const LyraBridgeException('Work not found', code: 404);
      }
      return ok(copy(w));
    },
    'GetWorksByTitle': (p) {
      final q = (p['title'] ?? '').toString().trim().toLowerCase();
      return ok(
        works
            .where((w) => (w['title'] ?? '').toString().toLowerCase().contains(q))
            .map(copy)
            .toList(),
      );
    },
    'tag.list': (p) => page(tags, p, const ['name', 'category']),
    'tag.get_entity_tags': (p) {
      final entityId = (p['entity_id'] ?? '').toString();
      final ids = entityTags[entityId] ?? const <String>[];
      return ok(tags.where((t) => ids.contains(t['id'])).map(copy).toList());
    },
    'ListAssets': (p) =>
        page(assets, p, const ['file_hash', 'mime_type', 'asset_type']),
    'GetAsset': (p) {
      final hash = (p['file_hash'] ?? '').toString();
      final asset = assets.where((a) => a['file_hash'] == hash).firstOrNull;
      if (asset == null) {
        throw const LyraBridgeException('Asset not found', code: 404);
      }
      return ok(copy(asset));
    },
    'ListAudio': (p) => page(audios.map(hydrateAudio).toList(), p, const [
      'pcm_hash',
      'parent_hash',
    ]),
    'GetAudio': (p) {
      final pcm = (p['pcm_hash'] ?? '').toString();
      final audio = audios.where((a) => a['pcm_hash'] == pcm).firstOrNull;
      if (audio == null) {
        throw const LyraBridgeException('Audio not found', code: 404);
      }
      return ok(hydrateAudio(audio));
    },
    'GetAudioVersions': (p) {
      var pcm = (p['pcm_hash'] ?? '').toString().trim();
      if (pcm.isEmpty) {
        final trackId = (p['track_id'] ?? '').toString().trim();
        pcm = (findById(tracks, trackId)?['pcm_hash'] ?? '').toString();
      }
      final target = audios.where((a) => a['pcm_hash'] == pcm).firstOrNull;
      if (target == null) {
        return ok(<Map<String, dynamic>>[]);
      }
      final parent = (target['parent_hash'] ?? '').toString();
      final root = parent.isEmpty ? pcm : parent;
      final family = audios
          .where((a) => a['pcm_hash'] == root || a['parent_hash'] == root)
          .map(hydrateAudio)
          .toList();
      return ok(family);
    },
    'ListImages': (p) =>
        page(images, p, const ['image_hash', 'file_hash', 'role']),
    'GetTrackCover': (_) => ok(<String, dynamic>{}),
    'GetAlbumCover': (_) => ok(<String, dynamic>{}),
    'GetArtistCover': (_) => ok(<String, dynamic>{}),
    'GetPlaylistCover': (_) => ok(<String, dynamic>{}),
    'GetTagCover': (_) => ok(<String, dynamic>{}),
    'GetWorkCover': (_) => ok(<String, dynamic>{}),
    'source_data.get_by_asset': (p) {
      final hash = (p['file_hash'] ?? '').toString();
      return ok(copy(sourceDataByAsset[hash] ?? const <String, dynamic>{}));
    },
    'audio.get_waveform': (p) {
      final pcm = (p['pcm_hash'] ?? p['track_id'] ?? '').toString();
      final points = (p['points'] as num?)?.toInt() ?? 120;
      return ok({
        'pcm_hash': pcm,
        'points': points,
        'peaks': const <List<double>>[],
        'rms': const <double>[],
      });
    },
  });
  return stub;
}

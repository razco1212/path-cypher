import 'dart:async';
import 'dart:io';

import 'package:file/file.dart';
import 'package:file/local.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pathplanner/services/log.dart';
import 'package:pathplanner/services/pplib_telemetry.dart';
import 'package:pathplanner/services/update_checker.dart';
import 'package:pathplanner/util/apriltags.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/widgets/error_popup.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';
import 'package:window_manager/window_manager.dart';
import 'package:pathplanner/pages/home_page.dart';
import 'package:pathplanner/pages/project/project_page.dart';

void main() async {
  final zone = Zone.current.fork(
    specification: ZoneSpecification(handleUncaughtError: (Zone self,
        ZoneDelegate parent,
        Zone zone,
        Object error,
        StackTrace stackTrace) async {
      zone.run(() async {
        Log.error('Uncaught Error', error, stackTrace);

        await windowManager.hide();

        WindowOptions windowOptions = const WindowOptions(
          size: Size(400, 280),
          minimumSize: Size(400, 280),
          maximumSize: Size(400, 280),
          center: true,
          title: 'Cypher Planner Error',
          titleBarStyle: TitleBarStyle.normal,
        );

        windowManager.waitUntilReadyToShow(windowOptions, () async {
          await windowManager.setSize(const Size(400, 280));
          await windowManager.show();
          await windowManager.focus();
        });

        SharedPreferences prefs = await SharedPreferences.getInstance();

        runApp(ErrorPopup(
          prefs: prefs,
          error: error,
          stackTrace: stackTrace,
        ));
      });
    }),
  );

  zone.run(() async {
    WidgetsFlutterBinding.ensureInitialized();
    AprilTagLayouts.ensureLoaded();
    await Log.init();
    await windowManager.ensureInitialized();
    PackageInfo packageInfo = await PackageInfo.fromPlatform();

    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      Log.error('Flutter Error', details.exception, details.stack);
    };

    Animate.restartOnHotReload = true;

    await windowManager.hide();
    await windowManager.setMinimumSize(const Size(640, 360));
    await windowManager.setSize(const Size(1280, 720));

    WindowOptions windowOptions = WindowOptions(
      size: const Size(1280, 720),
      minimumSize: const Size(640, 360),
      center: true,
      title: 'Cypher Planner',
      titleBarStyle:
          Platform.isMacOS ? TitleBarStyle.normal : TitleBarStyle.hidden,
    );

    windowManager.waitUntilReadyToShow(windowOptions, () async {
      // Open the way the user left it: maximized by default, otherwise their last size
      final windowPrefs = await SharedPreferences.getInstance();
      final savedWidth = windowPrefs.getDouble(PrefsKeys.windowWidth);
      final savedHeight = windowPrefs.getDouble(PrefsKeys.windowHeight);
      if (savedWidth != null &&
          savedHeight != null &&
          savedWidth >= 640 &&
          savedHeight >= 360) {
        await windowManager.setSize(Size(savedWidth, savedHeight));
        await windowManager.center();
      }
      await windowManager.show();
      await windowManager.focus();
      if (windowPrefs.getBool(PrefsKeys.windowMaximized) ??
          Defaults.windowMaximized) {
        await windowManager.maximize();
      }
    });

    SharedPreferences prefs = await SharedPreferences.getInstance();

    // Ensure saved host is an IP
    try {
      String? hostIP = prefs.getString(PrefsKeys.ntServerAddress);
      if (hostIP != null) {
        Uri.parseIPv4Address(hostIP);
      }
    } catch (_) {
      // Not a valid IP, reset to default
      prefs.setString(PrefsKeys.ntServerAddress, Defaults.ntServerAddress);
    }

    bool useSim =
        prefs.getBool(PrefsKeys.telemetryUseSim) ?? Defaults.telemetryUseSim;
    String telemetryAddress = useSim
        ? '127.0.0.1'
        : (prefs.getString(PrefsKeys.ntServerAddress) ??
            Defaults.ntServerAddress);

    PPLibTelemetry telemetry =
        PPLibTelemetry(serverBaseAddress: telemetryAddress);
    telemetry.recorder.attach(prefs);

    runApp(PathPlanner(
      appVersion: packageInfo.version,
      prefs: prefs,
      undoStack: ChangeStack(),
      telemetry: telemetry,
      updateChecker: UpdateChecker(),
    ));
  });
}

class PathPlanner extends StatefulWidget {
  final String appVersion;
  final FileSystem fs;
  final SharedPreferences prefs;
  final ChangeStack undoStack;
  final PPLibTelemetry telemetry;
  final UpdateChecker updateChecker;

  const PathPlanner({
    required this.appVersion,
    required this.prefs,
    required this.undoStack,
    required this.telemetry,
    required this.updateChecker,
    this.fs = const LocalFileSystem(),
    super.key,
  });

  @override
  State<PathPlanner> createState() => _PathPlannerState();
}

class _PathPlannerState extends State<PathPlanner> with WindowListener {
  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    AppPalette.selected.value = (widget.prefs.getInt(AppPalette.prefsKey) ?? 0)
        .clamp(0, AppPalette.presets.length - 1);
    AppPalette.selected.addListener(_onPaletteChanged);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    AppPalette.selected.removeListener(_onPaletteChanged);
    super.dispose();
  }

  // Remember the window size and whether it was maximized
  @override
  void onWindowMaximize() =>
      widget.prefs.setBool(PrefsKeys.windowMaximized, true);

  @override
  void onWindowUnmaximize() =>
      widget.prefs.setBool(PrefsKeys.windowMaximized, false);

  @override
  void onWindowResized() async {
    if (await windowManager.isMaximized()) return;
    final size = await windowManager.getSize();
    await widget.prefs.setDouble(PrefsKeys.windowWidth, size.width);
    await widget.prefs.setDouble(PrefsKeys.windowHeight, size.height);
  }

  void _onPaletteChanged() {
    setState(() {});
    widget.prefs.setInt(AppPalette.prefsKey, AppPalette.selected.value);
  }

  late Color _teamColor =
      Color(widget.prefs.getInt(PrefsKeys.teamColor) ?? Defaults.teamColor);

  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  void _goBack() {
    // Open editor tabs take priority: step back to the previous tab
    if (ProjectPage.backHandler?.call() ?? false) return;

    final nav = _navigatorKey.currentState;
    if (nav == null || !nav.canPop()) return;

    // Only go back from full pages (editors), never close dialogs by accident
    Route? top;
    nav.popUntil((route) {
      top = route;
      return true;
    });
    if (top is PageRoute) {
      // Same cleanup the on-screen back button does, so undo history never leaks between files
      widget.undoStack.clearHistory();
      nav.pop();
    }
  }

  // True-black surfaces with one accent (yellow by default, or the Team Color).
  ThemeData _buildTheme() {
    final p = AppPalette.current;
    // Team Color (Settings > App) replaces the yellow accent. The old PathPlanner
    // default blue-violet means "never customised", so it keeps the yellow.
    final accent = _teamColor.toARGB32() == 0xFF3F51B5 ? p.accent : _teamColor;
    final base = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
    );
    Color lift(double t) => Color.lerp(p.card, Colors.white, t)!;
    final scheme = base.copyWith(
      primary: accent,
      onPrimary: accent.computeLuminance() > 0.4 ? Colors.black : Colors.white,
      primaryContainer: Color.lerp(p.card, accent, 0.28),
      onPrimaryContainer: Color.lerp(accent, Colors.white, 0.6),
      secondary: p.accent2,
      onSecondary: Colors.black,
      tertiary: p.accent3,
      surface: p.surface,
      surfaceContainerLowest: p.ink,
      surfaceContainerLow: Color.lerp(p.surface, p.card, 0.5),
      surfaceContainer: p.card,
      surfaceContainerHigh: lift(0.05),
      surfaceContainerHighest: lift(0.09),
      onSurface: const Color(0xFFE8ECF0),
      onSurfaceVariant: const Color(0xFF9BA3AD),
      outline: const Color(0xFF5E6772),
      outlineVariant: lift(0.07),
      surfaceTint: Colors.transparent,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.ink,
      dividerColor: scheme.outlineVariant,
      cardTheme: CardThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: false,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigatorKey,
      title: 'Cypher Planner',
      builder: (context, child) => Listener(
        // Mouse "back" button goes back from an open path or auto, like a web browser
        onPointerDown: (event) {
          if (event.buttons & kBackMouseButton != 0) {
            _goBack();
          }
        },
        child: child,
      ),
      theme: _buildTheme(),
      home: HomePage(
        appVersion: widget.appVersion,
        prefs: widget.prefs,
        fs: widget.fs,
        undoStack: widget.undoStack,
        telemetry: widget.telemetry,
        updateChecker: widget.updateChecker,
        onTeamColorChanged: (Color color) {
          setState(() {
            _teamColor = color;
            widget.prefs.setInt(PrefsKeys.teamColor,
                int.parse(_teamColor.toHexString(), radix: 16));
          });
        },
      ),
    );
  }
}

/// One selectable look: very dark surfaces plus a single accent color.
class AppPalette {
  final String name;
  final Color ink; // window background
  final Color surface;
  final Color card;
  final Color accent;
  final Color accent2; // secondary highlight
  final Color accent3; // third highlight

  const AppPalette(this.name, this.ink, this.surface, this.card, this.accent,
      this.accent2, this.accent3);

  static const List<AppPalette> presets = [
    AppPalette(
        'OLED Lime',
        Color(0xFF000000),
        Color(0xFF070709),
        Color(0xFF0E0E11),
        Color(0xFFFFD60A),
        Color(0xFF22D3EE),
        Color(0xFFFF6B9D)),
  ];

  /// Index of the palette in use; changing it restyles the whole app.
  static final ValueNotifier<int> selected = ValueNotifier<int>(0);
  static AppPalette get current => presets[selected.value];

  static const String prefsKey = 'themePreset';
}

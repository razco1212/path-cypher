import 'dart:convert';
import 'dart:io';

import 'package:file/file.dart';
import 'package:file/local.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:pathplanner/util/deploy_dir.dart';
import 'package:flutter/services.dart';
import 'package:macos_secure_bookmarks/macos_secure_bookmarks.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pathplanner/pages/nav_grid_page.dart';
import 'package:pathplanner/pages/project/project_page.dart';
import 'package:pathplanner/pages/telemetry_page.dart';
import 'package:pathplanner/pages/welcome_page.dart';
import 'package:pathplanner/services/log.dart';
import 'package:pathplanner/services/pplib_telemetry.dart';
import 'package:pathplanner/services/update_checker.dart';
import 'package:pathplanner/util/prefs.dart';
import 'package:pathplanner/widgets/number_text_field.dart';
import 'package:pathplanner/widgets/custom_appbar.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:pathplanner/widgets/dialogs/settings_dialog.dart';
import 'package:pathplanner/widgets/pplib_update_card.dart';
import 'package:pathplanner/widgets/update_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:undo/undo.dart';
import 'package:url_launcher/url_launcher.dart';

class HomePage extends StatefulWidget {
  final String appVersion;
  final SharedPreferences prefs;
  final ValueChanged<Color> onTeamColorChanged;
  final FileSystem fs;
  final ChangeStack undoStack;
  final PPLibTelemetry telemetry;
  final UpdateChecker updateChecker;

  const HomePage({
    required this.appVersion,
    required this.prefs,
    required this.onTeamColorChanged,
    required this.fs,
    required this.undoStack,
    required this.telemetry,
    required this.updateChecker,
    super.key,
  });

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with TickerProviderStateMixin {
  Directory? _projectDir;
  late Directory _pathplannerDir;
  late Directory _choreoDir;
  final SecureBookmarks? _bookmarks =
      Platform.isMacOS ? SecureBookmarks() : null;
  final List<FieldImage> _fieldImages = FieldImage.offialFields();
  FieldImage? _fieldImage;
  late AnimationController _animController;
  late Animation<double> _scaleAnimation;
  final GlobalKey _key = GlobalKey();
  static const _settingsDir = 'settings.json';
  int _selectedPage = 0;
  final PageController _pageController = PageController();
  late bool _hotReload;

  FileSystem get fs => widget.fs;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKeyEvent);

    NumberTextField.imperial =
        widget.prefs.getBool(PrefsKeys.imperialUnits) ?? Defaults.imperialUnits;

    _animController = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 250));
    _scaleAnimation =
        CurvedAnimation(parent: _animController, curve: Curves.ease);

    _loadFieldImages().then((_) async {
      String? projectDir = widget.prefs.getString(PrefsKeys.currentProjectDir);
      if (projectDir != null && Platform.isMacOS && fs is LocalFileSystem) {
        if (widget.prefs.getString(PrefsKeys.macOSBookmark) != null) {
          try {
            await _bookmarks!.resolveBookmark(
                widget.prefs.getString(PrefsKeys.macOSBookmark)!);

            await _bookmarks
                .startAccessingSecurityScopedResource(fs.file(projectDir));
          } catch (e) {
            Log.error('Failed to resolve secure bookmarks', e);
            projectDir = null;
          }
        } else {
          projectDir = null;
        }
      }

      while (true) {
        if (projectDir != null) {
          try {
            if (!fs.directory(projectDir).existsSync()) {
              projectDir = null;
            }
          } catch (e, stack) {
            Log.error('Failed to check if project exists', e, stack);
            projectDir = null;
          }
        }

        projectDir ??= await Navigator.push(
          _key.currentContext!,
          PageRouteBuilder(
            pageBuilder: (context, anim1, anim2) => WelcomePage(
              appVersion: widget.appVersion,
            ),
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
          ),
        );

        try {
          await _initFromProjectDir(projectDir!);
          // Break from the loop if we've successfully loaded the project
          break;
        } catch (e, stack) {
          Log.error('Failed to initialize from project directory', e, stack);
        }
      }

      setState(() {
        _hotReload = widget.prefs.getBool(PrefsKeys.hotReloadEnabled) ??
            Defaults.hotReloadEnabled;

        String? selectedFieldName =
            widget.prefs.getString(PrefsKeys.fieldImage);
        if (selectedFieldName != null) {
          for (FieldImage image in _fieldImages) {
            if (image.name == selectedFieldName) {
              _fieldImage = image;
              break;
            }
          }
        }
      });

      _animController.forward();

      if (!(widget.prefs.getBool(PrefsKeys.seen2026ResetPopup) ?? false) &&
          (_fieldImage?.name != 'Rebuilt') &&
          mounted) {
        showDialog(
          context: this.context,
          barrierDismissible: false,
          builder: (context) {
            ColorScheme colorScheme = Theme.of(context).colorScheme;

            return AlertDialog(
              backgroundColor: colorScheme.surface,
              surfaceTintColor: colorScheme.surfaceTint,
              title: const Text('New Field Image Available'),
              content: const SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                        'The 2026 field image is now available. Would you like to set your field image to the 2026 field and reset the navgrid to the new default?'),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.prefs.setBool(PrefsKeys.seen2026ResetPopup, true);
                  },
                  child: const Text('No'),
                ),
                TextButton(
                  onPressed: () async {
                    Navigator.of(context).pop();
                    widget.prefs.setBool(PrefsKeys.seen2026ResetPopup, true);
                    setState(() {
                      _fieldImage = FieldImage.defaultField;
                      widget.prefs
                          .setString(PrefsKeys.fieldImage, _fieldImage!.name);
                    });

                    // Load default grid
                    String fileContent =
                        await DefaultAssetBundle.of(this.context)
                            .loadString('resources/default_navgrid.json');
                    fs
                        .file(join(_pathplannerDir.path, 'navgrid.json'))
                        .writeAsString(fileContent);
                  },
                  child: const Text('Yes (Recommended)'),
                ),
              ],
            );
          },
        );
      }
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    if (Platform.isMacOS && _projectDir != null) {
      _bookmarks!
          .stopAccessingSecurityScopedResource(fs.file(_projectDir!.path));
    }

    _pageController.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _key,
      appBar: CustomAppBar(
        titleWidget: Text(
          _projectDir == null ? 'Cypher Planner' : basename(_projectDir!.path),
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
        ),
      ),
      body: Row(
        children: [
          if (_projectDir != null) _buildRail(context),
          Expanded(
            child: ScaleTransition(
              scale: _scaleAnimation,
              child: _buildBody(context),
            ),
          ),
        ],
      ),
    );
  }

  // Ctrl+, (Cmd+, on macOS) opens settings. Uses the physical key position so it works on
  // any keyboard layout (e.g. Hebrew, where the comma key types a different letter).
  bool _onKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.physicalKey != PhysicalKeyboardKey.comma) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    final modifier =
        Platform.isMacOS ? keyboard.isMetaPressed : keyboard.isControlPressed;
    if (modifier && _projectDir != null && mounted) {
      _showSettingsDialog();
      return true;
    }
    return false;
  }

  // Slim always-visible rail instead of a hidden hamburger drawer
  Widget _buildRail(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final connected = widget.telemetry.isConnected;

    Widget item(int index, IconData icon, String label, {Color? dot}) {
      final selected = _selectedPage == index;
      return Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 300),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _handleDestinationSelected(index),
          child: Container(
            width: 64,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: selected ? cs.primary.withValues(alpha: 0.14) : null,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(icon,
                        color: selected ? cs.primary : cs.onSurfaceVariant),
                    if (dot != null)
                      Positioned(
                        right: -4,
                        top: -2,
                        child: CircleAvatar(radius: 4, backgroundColor: dot),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(label,
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? cs.primary : cs.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      );
    }

    Widget action(IconData icon, String label, VoidCallback onTap) {
      return Tooltip(
        message: label,
        child: IconButton(
          onPressed: onTap,
          icon: Icon(icon, color: cs.onSurfaceVariant),
        ),
      );
    }

    return Container(
      width: 76,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        border: Border(right: BorderSide(color: cs.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      child: Column(
        children: [
          item(0, Icons.dashboard_rounded, 'Project'),
          const SizedBox(height: 6),
          item(1, Icons.sports_esports_rounded, 'Simulate',
              dot: connected ? Colors.greenAccent : null),
          const SizedBox(height: 6),
          item(2, Icons.grid_on_rounded, 'Grid'),
          const Spacer(),
          action(Icons.folder_open_rounded, 'Open another project',
              _openProjectDialog),
          action(Icons.menu_book_rounded, 'Docs',
              () => launchUrl(Uri.parse('https://pathplanner.dev'))),
          action(
              Icons.settings_rounded,
              Platform.isMacOS ? 'Settings (Cmd+,)' : 'Settings (Ctrl+,)',
              _showSettingsDialog),
          Text('v${widget.appVersion}',
              style: TextStyle(fontSize: 9, color: cs.outline)),
        ],
      ),
    );
  }

  void _handleDestinationSelected(int index) {
    setState(() {
      _selectedPage = index;
      _pageController.animateToPage(
        _selectedPage,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeInOut,
      );
    });
  }

  void _showSettingsDialog() {
    showDialog(
      context: this.context,
      barrierDismissible: true, // Allow dismissing by tapping outside
      builder: (BuildContext context) {
        return Theme(
          data: Theme.of(context), // Use the current theme
          child: SettingsDialog(
            prefs: widget.prefs,
            onTeamColorChanged: widget.onTeamColorChanged,
            fieldImages: _fieldImages,
            selectedField: _fieldImage ?? FieldImage.defaultField,
            onFieldSelected: (FieldImage image) {
              setState(() {
                _fieldImage = image;
                if (!_fieldImages.contains(image)) {
                  _fieldImages.add(image);
                }
                widget.prefs.setString(PrefsKeys.fieldImage, image.name);
              });
              if (_projectDir != null) {
                _saveProjectSettingsToFile(_projectDir!);
              }
            },
            onSettingsChanged: _onProjectSettingsChanged,
          ),
        );
      },
    ).then((_) {
      // Ensure the app rebuilds correctly after dialog is closed
      setState(() {});
    });
  }

  Widget _buildBody(BuildContext context) {
    if (_projectDir != null) {
      return Stack(
        children: [
          Center(
            child: PageView(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                ProjectPage(
                  key: ValueKey(_projectDir!.path.hashCode),
                  prefs: widget.prefs,
                  fieldImage: _fieldImage ?? FieldImage.defaultField,
                  pathplannerDirectory: _pathplannerDir,
                  choreoDirectory: _choreoDir,
                  fs: fs,
                  undoStack: widget.undoStack,
                  telemetry: widget.telemetry,
                  hotReload: _hotReload,
                  onFoldersChanged: () =>
                      _saveProjectSettingsToFile(_projectDir!),
                  simulatePath: true,
                  watchChorDir: true,
                ),
                TelemetryPage(
                  fieldImage: _fieldImage ?? FieldImage.defaultField,
                  telemetry: widget.telemetry,
                  prefs: widget.prefs,
                ),
                NavGridPage(
                  deployDirectory: _pathplannerDir,
                  fs: fs,
                  fieldImage: _fieldImage ?? FieldImage.defaultField,
                ),
              ],
            ),
          ),
          Align(
            alignment: FractionalOffset.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  UpdateCard(
                    currentVersion: widget.appVersion,
                    updateChecker: widget.updateChecker,
                  ),
                  PPLibUpdateCard(
                    projectDir: _projectDir!,
                    fs: widget.fs,
                    updateChecker: widget.updateChecker,
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      return Container();
    }
  }

  void _onProjectSettingsChanged() {
    NumberTextField.imperial =
        widget.prefs.getBool(PrefsKeys.imperialUnits) ?? Defaults.imperialUnits;
    ProjectPage.settingsUpdated = true;
    _saveProjectSettingsToFile(_projectDir!);

    bool useSim = widget.prefs.getBool(PrefsKeys.telemetryUseSim) ??
        Defaults.telemetryUseSim;
    if (!useSim) {
      String serverAddress =
          widget.prefs.getString(PrefsKeys.ntServerAddress) ??
              Defaults.ntServerAddress;

      if (serverAddress != widget.telemetry.getServerAddress()) {
        widget.telemetry.setServerAddress(serverAddress);
      }
    }

    setState(() {
      _hotReload = widget.prefs.getBool(PrefsKeys.hotReloadEnabled) ??
          Defaults.hotReloadEnabled;
    });
  }

  Future<void> _loadProjectSettingsFromFile(Directory projectDir) async {
    File settingsFile = fs.file(join(_pathplannerDir.path, _settingsDir));

    var json = <String, dynamic>{};

    if (await settingsFile.exists()) {
      try {
        final fileContents = await settingsFile.readAsString();
        json = jsonDecode(fileContents);
      } catch (err, stack) {
        Log.error(
            'An error occurred while loading project settings', err, stack);
      }
    }

    _setPrefDoubleFromJSON(json, PrefsKeys.robotWidth, Defaults.robotWidth);
    _setPrefDoubleFromJSON(json, PrefsKeys.robotLength, Defaults.robotLength);
    widget.prefs.setBool(PrefsKeys.holonomicMode,
        json[PrefsKeys.holonomicMode] ?? Defaults.holonomicMode);
    widget.prefs.setStringList(
        PrefsKeys.pathFolders,
        (json[PrefsKeys.pathFolders] as List<dynamic>?)
                ?.map((e) => e as String)
                .toList() ??
            Defaults.pathFolders);
    widget.prefs.setStringList(
        PrefsKeys.autoFolders,
        (json[PrefsKeys.autoFolders] as List<dynamic>?)
                ?.map((e) => e as String)
                .toList() ??
            Defaults.autoFolders);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.defaultMaxVel, Defaults.defaultMaxVel);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.defaultMaxAccel, Defaults.defaultMaxAccel);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.defaultMaxAngVel, Defaults.defaultMaxAngVel);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.defaultMaxAngAccel, Defaults.defaultMaxAngAccel);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.defaultNominalVoltage, Defaults.defaultNominalVoltage);
    _setPrefDoubleFromJSON(json, PrefsKeys.robotMass, Defaults.robotMass);
    _setPrefDoubleFromJSON(json, PrefsKeys.robotMOI, Defaults.robotMOI);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.robotTrackwidth, Defaults.robotTrackwidth);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.driveWheelRadius, Defaults.driveWheelRadius);
    _setPrefDoubleFromJSON(json, PrefsKeys.driveGearing, Defaults.driveGearing);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.maxDriveSpeed, Defaults.maxDriveSpeed);
    widget.prefs.setString(PrefsKeys.driveMotor,
        json[PrefsKeys.driveMotor] ?? Defaults.driveMotor);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.driveCurrentLimit, Defaults.driveCurrentLimit);
    _setPrefDoubleFromJSON(json, PrefsKeys.wheelCOF, Defaults.wheelCOF);
    _setPrefDoubleFromJSON(json, PrefsKeys.flModuleX, Defaults.flModuleX);
    _setPrefDoubleFromJSON(json, PrefsKeys.flModuleY, Defaults.flModuleY);
    _setPrefDoubleFromJSON(json, PrefsKeys.frModuleX, Defaults.frModuleX);
    _setPrefDoubleFromJSON(json, PrefsKeys.frModuleY, Defaults.frModuleY);
    _setPrefDoubleFromJSON(json, PrefsKeys.blModuleX, Defaults.blModuleX);
    _setPrefDoubleFromJSON(json, PrefsKeys.blModuleY, Defaults.blModuleY);
    _setPrefDoubleFromJSON(json, PrefsKeys.brModuleX, Defaults.brModuleX);
    _setPrefDoubleFromJSON(json, PrefsKeys.brModuleY, Defaults.brModuleY);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.bumperOffsetX, Defaults.bumperOffsetX);
    _setPrefDoubleFromJSON(
        json, PrefsKeys.bumperOffsetY, Defaults.bumperOffsetY);
    widget.prefs.setStringList(
        PrefsKeys.robotFeatures,
        (json[PrefsKeys.robotFeatures] as List?)
                ?.map((e) => e as String)
                .toList() ??
            Defaults.robotFeatures);

    // Use the field this project was last edited with. Older projects (or a custom field that
    // is not installed on this computer) keep whatever field is currently selected.
    final projectField = json[PrefsKeys.fieldImage];
    if (projectField is String && mounted) {
      for (FieldImage image in _fieldImages) {
        if (image.name == projectField) {
          widget.prefs.setString(PrefsKeys.fieldImage, image.name);
          setState(() {
            _fieldImage = image;
          });
          break;
        }
      }
    }
  }

  void _setPrefDoubleFromJSON(
      Map<String, dynamic> json, String prefsKey, double defaultValue) {
    widget.prefs
        .setDouble(prefsKey, json[prefsKey]?.toDouble() ?? defaultValue);
  }

  void _saveProjectSettingsToFile(Directory projectDir) {
    File settingsFile = fs.file(join(_pathplannerDir.path, _settingsDir));

    if (!settingsFile.existsSync()) {
      settingsFile.createSync(recursive: true);
    }

    const JsonEncoder encoder = JsonEncoder.withIndent('  ');

    Map<String, dynamic> settings = {
      PrefsKeys.robotWidth:
          widget.prefs.getDouble(PrefsKeys.robotWidth) ?? Defaults.robotWidth,
      PrefsKeys.robotLength:
          widget.prefs.getDouble(PrefsKeys.robotLength) ?? Defaults.robotLength,
      PrefsKeys.holonomicMode: widget.prefs.getBool(PrefsKeys.holonomicMode) ??
          Defaults.holonomicMode,
      PrefsKeys.pathFolders:
          widget.prefs.getStringList(PrefsKeys.pathFolders) ??
              Defaults.pathFolders,
      PrefsKeys.autoFolders:
          widget.prefs.getStringList(PrefsKeys.autoFolders) ??
              Defaults.autoFolders,
      PrefsKeys.defaultMaxVel:
          widget.prefs.getDouble(PrefsKeys.defaultMaxVel) ??
              Defaults.defaultMaxVel,
      PrefsKeys.defaultMaxAccel:
          widget.prefs.getDouble(PrefsKeys.defaultMaxAccel) ??
              Defaults.defaultMaxAccel,
      PrefsKeys.defaultMaxAngVel:
          widget.prefs.getDouble(PrefsKeys.defaultMaxAngVel) ??
              Defaults.defaultMaxAngVel,
      PrefsKeys.defaultMaxAngAccel:
          widget.prefs.getDouble(PrefsKeys.defaultMaxAngAccel) ??
              Defaults.defaultMaxAngAccel,
      PrefsKeys.defaultNominalVoltage:
          widget.prefs.getDouble(PrefsKeys.defaultNominalVoltage) ??
              Defaults.defaultNominalVoltage,
      PrefsKeys.robotMass:
          widget.prefs.getDouble(PrefsKeys.robotMass) ?? Defaults.robotMass,
      PrefsKeys.robotMOI:
          widget.prefs.getDouble(PrefsKeys.robotMOI) ?? Defaults.robotMOI,
      PrefsKeys.robotTrackwidth:
          widget.prefs.getDouble(PrefsKeys.robotTrackwidth) ??
              Defaults.robotTrackwidth,
      PrefsKeys.driveWheelRadius:
          widget.prefs.getDouble(PrefsKeys.driveWheelRadius) ??
              Defaults.driveWheelRadius,
      PrefsKeys.driveGearing: widget.prefs.getDouble(PrefsKeys.driveGearing) ??
          Defaults.driveGearing,
      PrefsKeys.maxDriveSpeed:
          widget.prefs.getDouble(PrefsKeys.maxDriveSpeed) ??
              Defaults.maxDriveSpeed,
      PrefsKeys.driveMotor:
          widget.prefs.getString(PrefsKeys.driveMotor) ?? Defaults.driveMotor,
      PrefsKeys.driveCurrentLimit:
          widget.prefs.getDouble(PrefsKeys.driveCurrentLimit) ??
              Defaults.driveCurrentLimit,
      PrefsKeys.wheelCOF:
          widget.prefs.getDouble(PrefsKeys.wheelCOF) ?? Defaults.wheelCOF,
      PrefsKeys.flModuleX:
          widget.prefs.getDouble(PrefsKeys.flModuleX) ?? Defaults.flModuleX,
      PrefsKeys.flModuleY:
          widget.prefs.getDouble(PrefsKeys.flModuleY) ?? Defaults.flModuleY,
      PrefsKeys.frModuleX:
          widget.prefs.getDouble(PrefsKeys.frModuleX) ?? Defaults.frModuleX,
      PrefsKeys.frModuleY:
          widget.prefs.getDouble(PrefsKeys.frModuleY) ?? Defaults.frModuleY,
      PrefsKeys.blModuleX:
          widget.prefs.getDouble(PrefsKeys.blModuleX) ?? Defaults.blModuleX,
      PrefsKeys.blModuleY:
          widget.prefs.getDouble(PrefsKeys.blModuleY) ?? Defaults.blModuleY,
      PrefsKeys.brModuleX:
          widget.prefs.getDouble(PrefsKeys.brModuleX) ?? Defaults.brModuleX,
      PrefsKeys.brModuleY:
          widget.prefs.getDouble(PrefsKeys.brModuleY) ?? Defaults.brModuleY,
      PrefsKeys.bumperOffsetX:
          widget.prefs.getDouble(PrefsKeys.bumperOffsetX) ??
              Defaults.bumperOffsetX,
      PrefsKeys.bumperOffsetY:
          widget.prefs.getDouble(PrefsKeys.bumperOffsetY) ??
              Defaults.bumperOffsetY,
      PrefsKeys.robotFeatures:
          widget.prefs.getStringList(PrefsKeys.robotFeatures) ??
              Defaults.robotFeatures,
      // The field image is remembered per project, so switching projects switches the field
      if ((_fieldImage?.name ?? widget.prefs.getString(PrefsKeys.fieldImage)) !=
          null)
        PrefsKeys.fieldImage:
            _fieldImage?.name ?? widget.prefs.getString(PrefsKeys.fieldImage),
    };

    try {
      settingsFile.writeAsStringSync(encoder.convert(settings));
      Log.debug('Wrote project settings to file');
    } catch (err, stack) {
      Log.error('Error writing project settings', err, stack);
    }
  }

  void _openProjectDialog() async {
    String initialDirectory = _projectDir?.path ?? fs.currentDirectory.path;
    String? projectFolder = await getDirectoryPath(
        confirmButtonText: 'Open Project', initialDirectory: initialDirectory);
    if (projectFolder != null) {
      try {
        await _initFromProjectDir(projectFolder);
      } catch (e, stack) {
        Log.error('Failed to initialize from project directory', e, stack);
        // Try again
        _openProjectDialog();
      }
    }
  }

  Future<void> _initFromProjectDir(String projectDir) async {
    widget.prefs.setString(PrefsKeys.currentProjectDir, projectDir);

    if (Platform.isMacOS) {
      // Bookmark project on macos so it can be accessed again later
      String bookmark = await _bookmarks!.bookmark(fs.file(projectDir));
      widget.prefs.setString(PrefsKeys.macOSBookmark, bookmark);
    }

    // Find the deploy folder (src/main/deploy for most WPILib projects, but a deploy
    // folder in the project root is also supported)
    final deployDir = resolveDeployDirectory(fs, projectDir);
    _pathplannerDir = fs.directory(join(deployDir.path, 'pathplanner'));
    _choreoDir = fs.directory(join(deployDir.path, 'choreo'));

    await _pathplannerDir.create(recursive: true);

    // Assure that a navgrid file is present
    File navgridFile = fs.file(join(_pathplannerDir.path, 'navgrid.json'));
    navgridFile.exists().then((value) async {
      if (!value && mounted) {
        // Load default grid
        String fileContent = await DefaultAssetBundle.of(this.context)
            .loadString('resources/default_navgrid.json');
        fs
            .file(join(_pathplannerDir.path, 'navgrid.json'))
            .writeAsString(fileContent);
      }
    });

    // Clear event names
    if (projectDir != _projectDir?.path) {
      ProjectPage.events.clear();
    }

    // Load this project's settings (folders, robot config) BEFORE showing the project
    // page. The page reads the folder list once when it is created, so loading them
    // afterwards left it with the previous project's (often empty) folders.
    await _loadProjectSettingsFromFile(fs.directory(projectDir));

    if (!mounted) return;
    setState(() {
      _projectDir = fs.directory(projectDir);
    });
  }

  Future<void> _loadFieldImages() async {
    Directory appDir =
        fs.directory((await getApplicationSupportDirectory()).path);
    Directory imagesDir = fs.directory(join(appDir.path, 'custom_fields'));

    imagesDir.createSync(recursive: true);

    List<FileSystemEntity> fileEntities = imagesDir.listSync();
    for (FileSystemEntity e in fileEntities) {
      _fieldImages.add(FieldImage.custom(fs.file(e.path)));
    }
  }
}

import 'package:flutter/material.dart';
import 'package:pathplanner/widgets/app_settings.dart';
import 'package:pathplanner/widgets/field_image.dart';
import 'package:pathplanner/widgets/robot_config_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsDialog extends StatefulWidget {
  final VoidCallback onSettingsChanged;
  final ValueChanged<FieldImage> onFieldSelected;
  final List<FieldImage> fieldImages;
  final FieldImage selectedField;
  final SharedPreferences prefs;
  final ValueChanged<Color> onTeamColorChanged;

  const SettingsDialog({
    required this.onSettingsChanged,
    required this.onFieldSelected,
    required this.fieldImages,
    required this.selectedField,
    required this.prefs,
    required this.onTeamColorChanged,
    super.key,
  });

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog> {
  int _section = 0;

  @override
  Widget build(BuildContext context) {
    ColorScheme cs = Theme.of(context).colorScheme;

    Widget navItem(int i, IconData icon, String title, String subtitle) {
      final selected = _section == i;
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ListTile(
          selected: selected,
          selectedTileColor: cs.primary.withValues(alpha: 0.14),
          selectedColor: cs.primary,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          leading: Icon(icon),
          title:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
          onTap: () => setState(() => _section = i),
        ),
      );
    }

    // A full settings screen with its own side menu, not a small tabbed pop-up
    return Dialog(
      insetPadding: const EdgeInsets.all(32),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 760),
        child: Row(
          children: [
            Container(
              width: 280,
              color: cs.surfaceContainerLowest,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(8, 8, 8, 20),
                    child: Text('Settings',
                        style: TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w700)),
                  ),
                  navItem(0, Icons.smart_toy_rounded, 'Robot',
                      'Size, weight, speed limits'),
                  navItem(
                      1, Icons.tune_rounded, 'App', 'Field, colors, behavior'),
                  const Spacer(),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Done'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: IndexedStack(
                  index: _section,
                  children: [
                    RobotConfigSettings(
                      onSettingsChanged: widget.onSettingsChanged,
                      prefs: widget.prefs,
                    ),
                    AppSettings(
                      onSettingsChanged: widget.onSettingsChanged,
                      onFieldSelected: widget.onFieldSelected,
                      fieldImages: widget.fieldImages,
                      selectedField: widget.selectedField,
                      prefs: widget.prefs,
                      onTeamColorChanged: widget.onTeamColorChanged,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

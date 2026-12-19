import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:pathplanner/widgets/custom_appbar.dart';

class WelcomePage extends StatelessWidget {
  final String appVersion;

  const WelcomePage({required this.appVersion, super.key});

  @override
  Widget build(BuildContext context) {
    ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: CustomAppBar(
        titleWidget: const Text(
          'Cypher Planner',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
        ),
        automaticallyImplyLeading: false,
      ),
      // Scrolls instead of overflowing in a small window
      body: Center(
        child: SingleChildScrollView(
            child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 140,
                height: 140,
                child: Image.asset('images/icon.png'),
              ).animate().fadeIn(duration: 300.ms).scaleXY(begin: 0.9),
              const SizedBox(height: 20),
              Text(
                'Cypher Planner',
                style: TextStyle(
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface),
              ).animate().fadeIn(delay: 150.ms, duration: 300.ms),
              const SizedBox(height: 4),
              Text(
                'v$appVersion',
                style: TextStyle(fontSize: 16, color: colorScheme.secondary),
              ).animate().fadeIn(delay: 250.ms, duration: 300.ms),
              const SizedBox(height: 36),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
                ),
                child: Column(
                  children: [
                    Text(
                      'Open your robot project to start',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          color: colorScheme.onSurface),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Choose the main folder of your robot code (the one that contains src and build.gradle). Your paths and autos are saved inside it.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: () => _showOpenProjectDialog(context),
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('Open Robot Project',
                            style: TextStyle(fontSize: 18)),
                      ),
                    ),
                  ],
                ),
              )
                  .animate()
                  .fadeIn(delay: 350.ms, duration: 400.ms)
                  .slideY(begin: 0.1, curve: Curves.easeOut),
            ],
          ),
        )),
      ),
    );
  }

  void _showOpenProjectDialog(BuildContext context) async {
    String? projectFolder = await getDirectoryPath(
      confirmButtonText: 'Open Project',
      initialDirectory: Directory.current.path,
    );

    if (!context.mounted) return;

    if (projectFolder != null) {
      Navigator.pop(context, projectFolder);
    }
  }
}

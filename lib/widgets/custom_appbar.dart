import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:pathplanner/widgets/renamable_title.dart';
import 'package:pathplanner/widgets/window_buttons.dart';

class CustomAppBar extends AppBar {
  final Widget titleWidget;

  CustomAppBar({
    this.titleWidget = const Text('Cypher Planner'),
    super.key,
    super.leading,
    super.automaticallyImplyLeading,
  }) : super(
          actions: [
            if (!Platform.isMacOS) MinimizeWindowButton(),
            if (!Platform.isMacOS) MaximizeWindowButton(),
            if (!Platform.isMacOS) CloseWindowButton(),
          ],
          title: SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: titleWidget is RenamableTitle
                      // An editable title must not be part of the draggable/double-click-to-maximize
                      // area, otherwise selecting its text by double clicking resizes the window
                      ? Stack(
                          children: [
                            const Positioned.fill(child: _MoveWindowArea()),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: titleWidget,
                            ),
                          ],
                        )
                      : _MoveWindowArea(
                          child: Container(
                            alignment: Alignment.centerLeft,
                            child: titleWidget,
                          ),
                        ),
                ),
              ],
            ),
          ),
          elevation: 1,
        );
}

class _MoveWindowArea extends StatelessWidget {
  final Widget? child;

  const _MoveWindowArea({this.child});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (details) {
        windowManager.startDragging();
      },
      onDoubleTap: () async {
        if (await windowManager.isMaximized()) {
          windowManager.unmaximize();
        } else {
          windowManager.maximize();
        }
      },
      child: child ?? Container(),
    );
  }
}

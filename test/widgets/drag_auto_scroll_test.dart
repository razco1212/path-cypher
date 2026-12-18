import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/widgets/drag_auto_scroll.dart';

void main() {
  testWidgets('scrolls while pointer held near bottom edge', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(MaterialApp(
      home: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: 400,
            child: DragAutoScroll(
              controller: controller,
              child: SingleChildScrollView(
                controller: controller,
                child: const SizedBox(height: 2000, width: 300),
              ),
            ),
          )),
    ));

    final gesture = await tester.startGesture(const Offset(150, 200));
    await gesture.moveTo(const Offset(150, 390));
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.offset, greaterThan(0));

    await gesture.moveTo(const Offset(150, 200));
    final at = controller.offset;
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.offset, at);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}

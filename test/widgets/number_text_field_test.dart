import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pathplanner/widgets/number_text_field.dart';

void main() {
  _unitTests();
  group('feet mode', () {
    setUp(() => NumberTextField.imperial = true);
    tearDown(() => NumberTextField.imperial = false);

    testWidgets('shows lengths in feet and stores meters',
        (widgetTester) async {
      num? lastSubmit;

      await widgetTester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NumberTextField(
            initialValue: 3.048, // meters
            label: 'X Position (M)',
            onSubmitted: (value) => lastSubmit = value,
          ),
        ),
      ));

      expect(find.text('10.000'), findsOneWidget); // 3.048 m = 10 ft
      expect(find.text('X Position (FT)'), findsOneWidget);

      var textField = find.byType(TextField);

      // A plain number is feet
      await widgetTester.enterText(textField, '5');
      await widgetTester.testTextInput.receiveAction(TextInputAction.done);
      await widgetTester.pump();
      expect(lastSubmit, closeTo(1.524, 1e-6));

      // Typed units still work
      await widgetTester.enterText(textField, '12in');
      await widgetTester.testTextInput.receiveAction(TextInputAction.done);
      await widgetTester.pump();
      expect(lastSubmit, closeTo(0.3048, 1e-6));
    });

    testWidgets('speeds too, other fields are untouched', (widgetTester) async {
      await widgetTester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: [
            NumberTextField(initialValue: 3.048, label: 'Max Velocity (M/S)'),
            NumberTextField(initialValue: 90, label: 'Rotation (Deg)'),
          ]),
        ),
      ));

      expect(find.text('Max Velocity (FT/S)'), findsOneWidget);
      expect(find.text('10.000'), findsOneWidget);
      expect(find.text('Rotation (Deg)'), findsOneWidget);
      expect(find.text('90.000'), findsOneWidget);
    });
  });
  testWidgets('enter text', (widgetTester) async {
    num? lastSubmit;

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberTextField(
          initialValue: 0.0,
          label: 'Test Label',
          onSubmitted: (value) {
            lastSubmit = value;
          },
        ),
      ),
    ));

    var textField = find.byType(TextField);
    expect(textField, findsOneWidget);
    expect(find.text('0.000'), findsOneWidget);
    expect(find.text('Test Label'), findsOneWidget);

    // empty text
    await widgetTester.enterText(textField, '');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, isNull);

    // valid number
    await widgetTester.enterText(textField, '1.5');
    expect(find.text('1.5'), findsOneWidget);
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, 1.5);

    // invalid characters
    await widgetTester.enterText(textField, '10.25.1asdf');
    expect(find.text('10.25'), findsOneWidget);
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, 10.25);

    // evaluates expression
    await widgetTester.enterText(textField, '10*2.5');
    expect(find.text('10*2.5'), findsOneWidget);
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, 25);
  });

  testWidgets('increment arrow key up', (widgetTester) async {
    num? lastSubmit;

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberTextField(
          initialValue: 0.0,
          label: 'Test Label',
          arrowKeyIncrement: 1.0,
          onSubmitted: (value) {
            lastSubmit = value;
          },
        ),
      ),
    ));

    var textField = find.byType(TextField);
    await widgetTester.tap(textField);

    await widgetTester.pumpAndSettle();

    await simulateKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await widgetTester.pump();
    await simulateKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await widgetTester.pump();

    expect(lastSubmit, closeTo(1.0, 0.01));
  });

  testWidgets('increment arrow key up partial', (widgetTester) async {
    num? lastSubmit;

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberTextField(
          initialValue: 0.7,
          label: 'Test Label',
          arrowKeyIncrement: 1.0,
          onSubmitted: (value) {
            lastSubmit = value;
          },
        ),
      ),
    ));

    var textField = find.byType(TextField);
    await widgetTester.tap(textField);

    await widgetTester.pumpAndSettle();

    await simulateKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await widgetTester.pump();
    await simulateKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await widgetTester.pump();

    expect(lastSubmit, closeTo(1.0, 0.01));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberTextField(
          initialValue: 0.2,
          label: 'Test Label',
          arrowKeyIncrement: 1.0,
          onSubmitted: (value) {
            lastSubmit = value;
          },
        ),
      ),
    ));

    textField = find.byType(TextField);
    await widgetTester.tap(textField);

    await widgetTester.pumpAndSettle();

    await simulateKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await widgetTester.pump();
    await simulateKeyUpEvent(LogicalKeyboardKey.arrowUp);
    await widgetTester.pump();

    expect(lastSubmit, closeTo(1.0, 0.01));
  });

  testWidgets('increment arrow key down', (widgetTester) async {
    num? lastSubmit;

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberTextField(
          initialValue: 0.0,
          label: 'Test Label',
          arrowKeyIncrement: 1.0,
          onSubmitted: (value) {
            lastSubmit = value;
          },
        ),
      ),
    ));

    var textField = find.byType(TextField);
    await widgetTester.tap(textField);

    await widgetTester.pumpAndSettle();

    await simulateKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await widgetTester.pump();
    await simulateKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await widgetTester.pump();

    expect(lastSubmit, closeTo(-1.0, 0.01));
  });

  testWidgets('increment arrow key partial', (widgetTester) async {
    num? lastSubmit;

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberTextField(
          initialValue: -0.2,
          label: 'Test Label',
          arrowKeyIncrement: 1.0,
          onSubmitted: (value) {
            lastSubmit = value;
          },
        ),
      ),
    ));

    var textField = find.byType(TextField);
    await widgetTester.tap(textField);

    await widgetTester.pumpAndSettle();

    await simulateKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await widgetTester.pump();
    await simulateKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await widgetTester.pump();

    expect(lastSubmit, closeTo(-1.0, 0.01));

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberTextField(
          initialValue: -0.7,
          label: 'Test Label',
          arrowKeyIncrement: 1.0,
          onSubmitted: (value) {
            lastSubmit = value;
          },
        ),
      ),
    ));

    textField = find.byType(TextField);
    await widgetTester.tap(textField);

    await widgetTester.pumpAndSettle();

    await simulateKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await widgetTester.pump();
    await simulateKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await widgetTester.pump();

    expect(lastSubmit, closeTo(-1.0, 0.01));
  });
}

void _unitTests() {
  testWidgets('imperial units are converted', (widgetTester) async {
    num? lastSubmit;

    await widgetTester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          NumberTextField(
            key: const Key('len'),
            initialValue: 0.0,
            label: 'Width (M)',
            onSubmitted: (value) => lastSubmit = value,
          ),
          NumberTextField(
            key: const Key('mass'),
            initialValue: 0.0,
            label: 'Mass (KG)',
            onSubmitted: (value) => lastSubmit = value,
          ),
        ]),
      ),
    ));

    final len = find.descendant(
        of: find.byKey(const Key('len')), matching: find.byType(TextField));
    final mass = find.descendant(
        of: find.byKey(const Key('mass')), matching: find.byType(TextField));

    await widgetTester.enterText(len, '2in');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, closeTo(0.0508, 1e-9));

    await widgetTester.enterText(len, '5ft+3in');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, closeTo(1.6002, 1e-9));

    await widgetTester.enterText(len, '30cm');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, closeTo(0.3, 1e-9));

    await widgetTester.enterText(mass, '150lb');
    await widgetTester.testTextInput.receiveAction(TextInputAction.done);
    await widgetTester.pump();
    expect(lastSubmit, closeTo(68.0388555, 1e-6));
  });
}

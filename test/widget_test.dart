import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:hunar_near_me/core/models/models.dart';
import 'package:hunar_near_me/features/auth/auth_screens.dart';
import 'package:hunar_near_me/features/location/location_picker.dart';
import 'package:hunar_near_me/main.dart';
import 'package:hunar_near_me/screens/scr_001_welcome.dart';

void _phoneSize(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('App opens on the Welcome screen at 360x740',
      (WidgetTester tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(child: HunarApp()));
    await tester.pumpAndSettle();
    expect(find.text('Find trusted skilled professionals near you'),
        findsOneWidget);
    expect(find.text('Register as Customer'), findsOneWidget);
    expect(find.text('Register as Worker'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Service cards show selection feedback and selected count',
      (WidgetTester tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: ChooseServiceScreen())));
    await tester.pumpAndSettle();

    await tester.tap(
        find.byKey(const ValueKey('service-category-Electrician')));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Register screen fits 360x740 without overflow',
      (WidgetTester tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: SignupScreen(role: 'customer'))));
    await tester.pumpAndSettle();
    expect(find.text('Verify with Email'), findsOneWidget);
    expect(find.text('Verify with Mobile'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Worker register screen fits 360x740 without overflow',
      (WidgetTester tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: SignupScreen(role: 'worker'))));
    await tester.pumpAndSettle();
    expect(find.text('Select Your Main Profession'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('OTP screen shows masked number and fits 360x740',
      (WidgetTester tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(
            home: OtpScreen(
                data: SignupData(
                    role: 'customer',
                    name: 'Test User',
                    phone: '03001234567',
                    password: 'secret123')))));
    await tester.pump();
    expect(find.text('Verify your number'), findsOneWidget);
    expect(find.text('+92 3•• ••• ••67'), findsOneWidget);
    expect(find.textContaining('Resend in'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Let the resend countdown finish so no timer is left pending.
    await tester.pump(const Duration(seconds: 61));
  });

  testWidgets('Welcome screen supports prototype negative margins',
      (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scr001Welcome()));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Location picker shows real map UI without a Google key',
      (WidgetTester tester) async {
    _phoneSize(tester);
    await tester.pumpWidget(
      const ProviderScope(
          child: MaterialApp(home: LocationPickerScreen(showTiles: false))),
    );
    await tester.pump();
    expect(find.text('Search here — find a place'), findsOneWidget);
    expect(find.text('SELECTED LOCATION'), findsOneWidget);
    expect(find.text('Confirm location'), findsOneWidget);
    expect(find.byIcon(Icons.location_on), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/app_config.dart';
import 'core/branding.dart';
import 'core/build_flags.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'core/data/notifications.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb) {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  }
  runApp(const ProviderScope(child: FirebaseBootstrap()));
}

class FirebaseBootstrap extends ConsumerStatefulWidget {
  const FirebaseBootstrap({super.key});

  @override
  ConsumerState<FirebaseBootstrap> createState() => _FirebaseBootstrapState();
}

class _FirebaseBootstrapState extends ConsumerState<FirebaseBootstrap> {
  bool? _firebaseReady;
  bool _splashDone = false;

  @override
  void initState() {
    super.initState();
    Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _splashDone = true);
    });
    _initializeFirebase();
  }

  Future<void> _initializeFirebase() async {
    try {
      await Firebase.initializeApp(
        // Web has no google-services.json, so the public Firebase web
        // config is passed explicitly (same project as Android).
        options: kIsWeb
            ? const FirebaseOptions(
                apiKey: 'AIzaSyDw-dogb9zqOLBPzyCYBgzrihIk-kqDah8',
                authDomain: 'hunar-near-me.firebaseapp.com',
                projectId: 'hunar-near-me',
                storageBucket: 'hunar-near-me.firebasestorage.app',
                messagingSenderId: '392060917803',
                appId: '1:392060917803:web:hunarnearmeweb',
              )
            : null,
      ).timeout(const Duration(seconds: 15));
      AppConfig.firebaseReady = true;
      // The splash already read the on-device branding; re-read it
      // now so the live logo/app name stream starts.
      ref.read(brandingRefreshProvider.notifier).state++;
      if (mounted) setState(() => _firebaseReady = true);
    } catch (error) {
      debugPrint('Firebase initialization failed: $error');
      if (mounted) {
        setState(() => _firebaseReady = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_firebaseReady != null && _splashDone) {
      // Even when Firebase could not start, the app opens: Welcome shows an
      // honest "Phone verification is not set up yet" banner instead of a
      // dead-end error screen.
      AppConfig.firebaseReady = _firebaseReady!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          final path = appRouter.routerDelegate.currentConfiguration.uri.path;
          if (_firebaseReady! &&
              FirebaseAuth.instance.currentUser != null &&
              path == '/') {
            appRouter.go('/home');
          }
        } catch (_) {}
      });
      return const HunarApp();
    }
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('en'),
      theme: buildTheme(),
      darkTheme: buildTheme(),
      themeMode: ThemeMode.system,
      home: const SplashScreen(),
    );
  }
}

class HunarApp extends ConsumerWidget {
  const HunarApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
        // Task-switcher title follows the admin-set name; the
        // private Admin APK keeps its own label. The web build ships
        // with Admin included but is still the public app, so it
        // keeps the public name in the browser tab.
        title: (kAdminBuild && !kIsWeb) ? appLabel : ref.watch(appNameProvider),
        debugShowCheckedModeBanner: false,
        locale: const Locale('en'),
        supportedLocales: const [Locale('en')],
        theme: buildTheme(),
        routerConfig: appRouter,
      );
}

/// First screen on every launch: animated logo + loading, then the
/// router replaces it (back never returns here).
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..forward();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    return Scaffold(
      backgroundColor: dark ? const Color(0xFF0B1F16) : const Color(0xFFF3FAF5),
      body: Center(
          child: FadeTransition(
        opacity: _c,
        child: ScaleTransition(
          scale: Tween(begin: .82, end: 1.0)
              .animate(CurvedAnimation(parent: _c, curve: Curves.easeOutBack)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const BrandingLogo(size: 128),
            const SizedBox(height: 18),
            BrandingAppName(
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: dark ? Colors.white : const Color(0xFF0A5C35))),
            const SizedBox(height: 8),
            Text('Skilled help near you',
                style: TextStyle(
                    color: dark ? Colors.white70 : const Color(0xFF6B7280))),
            const SizedBox(height: 28),
            const SizedBox(width: 44, child: LinearProgressIndicator()),
          ]),
        ),
      )),
    );
  }
}

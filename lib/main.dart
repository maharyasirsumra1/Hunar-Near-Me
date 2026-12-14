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

  @override
  void initState() {
    super.initState();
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
    if (_firebaseReady != null) {
      // Even when Firebase could not start, the app opens: Welcome shows an
      // honest "Phone verification is not set up yet" banner instead of a
      // dead-end error screen.
      AppConfig.firebaseReady = _firebaseReady!;
      return const HunarApp();
    }
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('en'),
      theme: buildTheme(),
      home: const Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 34,
                  backgroundColor: Color(0xFFE8F5EE),
                  child: Icon(Icons.handyman_outlined,
                      size: 34, color: Color(0xFF0A5C35)),
                ),
                SizedBox(height: 18),
                BrandingAppName(
                    textAlign: TextAlign.center,
                    style:
                        TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                SizedBox(height: 6),
                Text('Skilled help near you',
                    style: TextStyle(color: Color(0xFF6B7280))),
                SizedBox(height: 24),
                CircularProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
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
        title: (kAdminBuild && !kIsWeb)
            ? appLabel
            : ref.watch(appNameProvider),
        debugShowCheckedModeBanner: false,
        locale: const Locale('en'),
        supportedLocales: const [Locale('en')],
        theme: buildTheme(),
        routerConfig: appRouter,
      );
}

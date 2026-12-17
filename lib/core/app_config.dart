/// App-wide constants and runtime flags.
class AppConfig {
  static const String appVersion = '5.1.11';
  static const String versionLabel = 'Version 5.1.11';

  /// In-app logo artwork (worker mascot in a green location pin).
  static const String logoAsset = 'assets/logo/hunar_logo.png';

  /// Customer support phone / WhatsApp number.
  static const String supportPhoneDisplay = '0326 2630381';
  static const String supportPhoneIntl = '+923262630381';
  static const String supportWhatsAppUrl = 'https://wa.me/923262630381';

  /// Set by main() after Firebase.initializeApp(). When false the app still
  /// opens, but phone verification shows an honest "not set up yet" state.
  static bool firebaseReady = false;
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme/app_colors.dart';

/// App branding: logo (v5.1.7) and in-app name (v5.1.9).
///
/// The SuperAdmin can set any in-app logo and app name from the
/// private Admin build (Admin > More > App logo / Branding). The
/// image is uploaded to Firebase Storage
/// (`branding/logo_<timestamp>.jpg`) and its URL, plus the app
/// name, are written to Firestore `appConfig/branding`
/// (`{logoUrl, appName, updatedAt, updatedBy}`, public read,
/// SuperAdmin write). Every install streams that document, so the
/// in-app logo and name update for all users immediately. The
/// home-screen launcher icon and label are part of the installed
/// package and only change with a new app release.
///
/// When no backend is available (demo preview / rules not deployed
/// yet) the admin screen saves the picked logo and name on this
/// device only (SharedPreferences) and labels them "Demo / this
/// device only"; the app still shows them in-app on that phone.
///
/// Resolution order everywhere: remote (Firestore) > local demo
/// (this device) > bundled default asset / [kDefaultAppName]. Any
/// load error or offline state falls back gracefully, never a
/// broken image or an empty name.

/// Bundled default logo. This is the fallback whenever no remote or
/// local demo logo is set.
const String kDefaultLogoAsset = 'assets/logo/hunar_logo.png';

/// Default in-app name, shown whenever no remote or local demo name
/// is set (and the value a reset returns to).
const String kDefaultAppName = 'Hunar Near Me';

/// App-name length limits, enforced in the admin screen, here, and
/// in the Firestore rules.
const int kMinAppNameLength = 2;
const int kMaxAppNameLength = 40;

/// Firestore document that carries the live logo URL and app name.
const String kBrandingCollection = 'appConfig';
const String kBrandingDoc = 'branding';

enum BrandingLogoSource { remote, localDemo, defaultAsset }

enum BrandingNameSource { remote, localDemo, defaultName }

/// Trims [raw] and returns it when it is a usable app name
/// ([kMinAppNameLength]-[kMaxAppNameLength] characters), else null.
/// Pure and unit-testable; used for admin input, the Firestore
/// `appName` field, and the on-device demo copy alike, so a bad
/// value from any source falls back instead of breaking the UI.
String? normalizeAppName(Object? raw) {
  if (raw is! String) return null;
  final name = raw.trim();
  if (name.length < kMinAppNameLength || name.length > kMaxAppNameLength) {
    return null;
  }
  return name;
}

/// Plain-English validation message for the admin name field, or
/// null when [raw] is a usable app name.
String? appNameError(String raw) => normalizeAppName(raw) == null
    ? 'App name must be $kMinAppNameLength to $kMaxAppNameLength characters.'
    : null;

/// The resolved logo and app name for the whole app.
class BrandingConfig {
  const BrandingConfig._({
    this.logoUrl,
    this.localLogoBytes,
    this.appName = kDefaultAppName,
    this.appNameSource = BrandingNameSource.defaultName,
  });

  /// Remote logo URL from `appConfig/branding`, when set.
  final String? logoUrl;

  /// Logo saved on this device only (demo fallback), when set.
  final Uint8List? localLogoBytes;

  /// Resolved in-app name: remote `appName` > local demo name >
  /// [kDefaultAppName]. Never empty.
  final String appName;

  /// Where [appName] came from.
  final BrandingNameSource appNameSource;

  static const BrandingConfig defaultConfig = BrandingConfig._();

  /// Pure resolution, unit-testable without Firebase.
  /// Empty strings / undecodable base64 count as "not set", and an
  /// app name outside the length limits counts as "not set" too.
  factory BrandingConfig.resolve({
    String? remoteUrl,
    String? localBase64,
    Object? remoteAppName,
    Object? localAppName,
  }) {
    final url = (remoteUrl ?? '').trim();
    Uint8List? bytes;
    final local = (localBase64 ?? '').trim();
    if (local.isNotEmpty) {
      try {
        final decoded = base64Decode(local);
        if (decoded.isNotEmpty) bytes = decoded;
      } catch (_) {
        bytes = null; // corrupt local copy: fall through to default
      }
    }
    final remoteName = normalizeAppName(remoteAppName);
    final localName = normalizeAppName(localAppName);
    return BrandingConfig._(
      logoUrl: url.isEmpty ? null : url,
      localLogoBytes: bytes,
      appName: remoteName ?? localName ?? kDefaultAppName,
      appNameSource: remoteName != null
          ? BrandingNameSource.remote
          : localName != null
              ? BrandingNameSource.localDemo
              : BrandingNameSource.defaultName,
    );
  }

  /// Parses one `appConfig/branding` snapshot (null when the
  /// document does not exist yet), keeping the on-device demo logo
  /// and name as fallbacks. Wrong-typed fields count as "not set".
  factory BrandingConfig.fromFirestore(
    Map<String, dynamic>? data, {
    String? localBase64,
    String? localAppName,
  }) =>
      BrandingConfig.resolve(
        remoteUrl:
            data?['logoUrl'] is String ? data!['logoUrl'] as String : null,
        localBase64: localBase64,
        remoteAppName: data?['appName'],
        localAppName: localAppName,
      );

  bool get isNameRemote => appNameSource == BrandingNameSource.remote;
  bool get isNameLocalDemo => appNameSource == BrandingNameSource.localDemo;
  bool get isNameDefault => appNameSource == BrandingNameSource.defaultName;

  /// Short English label for the name source in admin/status UI.
  String get appNameSourceLabel => switch (appNameSource) {
        BrandingNameSource.remote => 'Live name (all users)',
        BrandingNameSource.localDemo => 'This device only',
        BrandingNameSource.defaultName => 'Default app name',
      };

  BrandingLogoSource get source => logoUrl != null
      ? BrandingLogoSource.remote
      : localLogoBytes != null
          ? BrandingLogoSource.localDemo
          : BrandingLogoSource.defaultAsset;

  bool get isRemote => source == BrandingLogoSource.remote;
  bool get isLocalDemo => source == BrandingLogoSource.localDemo;
  bool get isDefault => source == BrandingLogoSource.defaultAsset;

  /// Short English label for admin/status UI.
  String get sourceLabel => switch (source) {
        BrandingLogoSource.remote => 'Live logo (all users)',
        BrandingLogoSource.localDemo => 'This device only',
        BrandingLogoSource.defaultAsset => 'Default app logo',
      };

  ImageProvider get imageProvider => switch (source) {
        BrandingLogoSource.remote => NetworkImage(logoUrl!),
        BrandingLogoSource.localDemo => MemoryImage(localLogoBytes!),
        BrandingLogoSource.defaultAsset => const AssetImage(kDefaultLogoAsset),
      };
}

/// On-device demo logo storage. Small by design: the admin picker
/// downscales before saving, and oversized images are refused here
/// instead of bloating SharedPreferences.
class BrandingLocalStore {
  static const String prefsKey = 'branding_local_logo_base64';

  /// On-device demo app name (same fallback pattern as the logo).
  static const String namePrefsKey = 'branding_local_app_name';

  /// ~525 KB of image bytes once base64-encoded.
  static const int maxBase64Length = 700000;

  static Future<String?> loadBase64() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(prefsKey);
    } catch (_) {
      return null;
    }
  }

  /// Returns false when the image is too large to keep on-device.
  static Future<bool> saveBytes(Uint8List bytes) async {
    final encoded = base64Encode(bytes);
    if (encoded.length > maxBase64Length) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(prefsKey, encoded);
  }

  /// Clears the on-device demo logo only; the demo app name is
  /// cleared separately so resetting one never resets the other.
  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKey);
  }

  static Future<String?> loadAppName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(namePrefsKey);
    } catch (_) {
      return null;
    }
  }

  /// Saves the demo app name on this device. Returns false when the
  /// name is outside the length limits (nothing is stored then).
  static Future<bool> saveAppName(String name) async {
    final normalized = normalizeAppName(name);
    if (normalized == null) return false;
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(namePrefsKey, normalized);
  }

  static Future<void> clearAppName() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(namePrefsKey);
  }
}

/// Where a save/reset of the app name actually landed.
enum BrandingNameSaveOutcome {
  /// Written to Firestore `appConfig/branding` for all users.
  live,

  /// Kept on this device only (demo preview, or the live write
  /// failed and [BrandingNameSaveResult.error] says why).
  localDemo,

  /// Rejected by validation; nothing was saved anywhere.
  invalid,
}

class BrandingNameSaveResult {
  const BrandingNameSaveResult(this.outcome, this.appName, {this.error});

  final BrandingNameSaveOutcome outcome;

  /// The resolved name after the save/reset (the default name after
  /// a reset; the trimmed input after a save).
  final String appName;

  /// The live-write failure when the save fell back to this device.
  final Object? error;

  bool get isLive => outcome == BrandingNameSaveOutcome.live;
  bool get isLocalDemo => outcome == BrandingNameSaveOutcome.localDemo;
  bool get isInvalid => outcome == BrandingNameSaveOutcome.invalid;
}

/// Saves [rawName] as the in-app name. With [writeRemote] (the admin
/// screen passes the Firestore merge write) the name goes live for
/// all users and any on-device demo copy is dropped; without it, or
/// when the live write fails, the name is kept on this device only
/// and labelled demo by the caller. The writer is injected so this
/// logic is unit-testable with a fake, no Firebase needed.
Future<BrandingNameSaveResult> saveBrandingAppName({
  required String rawName,
  Future<void> Function(String appName)? writeRemote,
}) async {
  final name = normalizeAppName(rawName);
  if (name == null) {
    return const BrandingNameSaveResult(
        BrandingNameSaveOutcome.invalid, kDefaultAppName);
  }
  if (writeRemote == null) {
    await BrandingLocalStore.saveAppName(name);
    return BrandingNameSaveResult(BrandingNameSaveOutcome.localDemo, name);
  }
  try {
    await writeRemote(name);
  } catch (e) {
    await BrandingLocalStore.saveAppName(name);
    return BrandingNameSaveResult(BrandingNameSaveOutcome.localDemo, name,
        error: e);
  }
  await BrandingLocalStore.clearAppName();
  return BrandingNameSaveResult(BrandingNameSaveOutcome.live, name);
}

/// Resets the in-app name to [kDefaultAppName]. The live reset
/// writes `appName: ''` (never a delete, same pattern as the logo),
/// which every install resolves back to the default. Falls back to
/// clearing this device only, labelled demo, when there is no live
/// writer or the write fails.
Future<BrandingNameSaveResult> resetBrandingAppName({
  Future<void> Function(String appName)? writeRemote,
}) async {
  if (writeRemote != null) {
    try {
      await writeRemote('');
    } catch (e) {
      await BrandingLocalStore.clearAppName();
      return BrandingNameSaveResult(
          BrandingNameSaveOutcome.localDemo, kDefaultAppName,
          error: e);
    }
    await BrandingLocalStore.clearAppName();
    return const BrandingNameSaveResult(
        BrandingNameSaveOutcome.live, kDefaultAppName);
  }
  await BrandingLocalStore.clearAppName();
  return const BrandingNameSaveResult(
      BrandingNameSaveOutcome.localDemo, kDefaultAppName);
}

/// Bump after a local demo save/reset so [brandingProvider] re-reads
/// SharedPreferences immediately (remote saves stream in by
/// themselves).
final brandingRefreshProvider = StateProvider<int>((_) => 0);

/// Live branding for the whole app. Emits the local/default logo
/// first (no blank flash, works offline and signed-out — the
/// Firestore document is public-read), then streams
/// `appConfig/branding` when Firebase is available. Stream errors
/// (offline, rules not deployed yet) keep the local/default logo.
final brandingProvider = StreamProvider<BrandingConfig>((ref) async* {
  ref.watch(brandingRefreshProvider);
  final local = await BrandingLocalStore.loadBase64();
  final localName = await BrandingLocalStore.loadAppName();
  yield BrandingConfig.resolve(localBase64: local, localAppName: localName);
  if (Firebase.apps.isEmpty) return;
  try {
    await for (final snap in FirebaseFirestore.instance
        .collection(kBrandingCollection)
        .doc(kBrandingDoc)
        .snapshots()) {
      yield BrandingConfig.fromFirestore(snap.data(),
          localBase64: local, localAppName: localName);
    }
  } catch (_) {
    // Offline / permission not deployed yet: keep local/default.
    yield BrandingConfig.resolve(localBase64: local, localAppName: localName);
  }
});

/// The resolved in-app name for the whole app. Updates live when
/// the SuperAdmin saves a new name (Firestore stream) or a demo
/// name is saved/reset on this device (refresh bump). Falls back to
/// [kDefaultAppName] until the first branding value arrives.
final appNameProvider = Provider<String>((ref) =>
    ref.watch(brandingProvider).valueOrNull?.appName ?? kDefaultAppName);

/// The in-app name as text, wherever it is shown (welcome, login,
/// home header, about/settings). [prefix]/[suffix] wrap the name in
/// the same [Text] so lines like "<name> support" or
/// "<name> · v5.1.9" stay one text run.
class BrandingAppName extends ConsumerWidget {
  const BrandingAppName({
    super.key,
    this.style,
    this.textAlign,
    this.prefix = '',
    this.suffix = '',
    this.maxLines,
    this.overflow,
  });

  final TextStyle? style;
  final TextAlign? textAlign;
  final String prefix;
  final String suffix;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Text(
        '$prefix${ref.watch(appNameProvider)}$suffix',
        style: style,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      );
}

/// The app logo, wherever it is shown (welcome, login, home, about,
/// admin preview). Shows the admin-set logo when one exists, else
/// the bundled default asset. A network/asset failure falls back to
/// the default asset, then to a plain placeholder — never a broken
/// image icon.
///
/// Swap-in: replace `Image.asset('assets/logo/hunar_logo.png', ...)`
/// with `const BrandingLogo(size: ...)` (or width/height/fit).
class BrandingLogo extends ConsumerWidget {
  const BrandingLogo({
    super.key,
    this.size,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.borderRadius,
  });

  /// Square size shortcut; [width]/[height] win when given.
  final double? size;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;

  double? get _w => width ?? size;
  double? get _h => height ?? size;

  Widget _image(ImageProvider provider) => Image(
        // Decode near display size; the provider itself is cached by
        // Flutter's image cache, so repeat shows are instant.
        image: _w == null
            ? provider
            : ResizeImage(provider, width: (_w! * 3).round()),
        width: _w,
        height: _h,
        fit: fit,
        errorBuilder: (_, __, ___) => _fallback(),
      );

  Widget _fallback() => Image.asset(
        kDefaultLogoAsset,
        width: _w,
        height: _h,
        fit: fit,
        errorBuilder: (_, __, ___) => Container(
          width: _w,
          height: _h,
          decoration: BoxDecoration(
            color: AppColors.tint,
            borderRadius: borderRadius ?? BorderRadius.circular(12),
          ),
          child: Icon(Icons.eco_outlined,
              color: AppColors.primary, size: (_w ?? _h ?? 48) * 0.55),
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config =
        ref.watch(brandingProvider).valueOrNull ?? BrandingConfig.defaultConfig;
    final logo = config.isDefault ? _fallback() : _image(config.imageProvider);
    if (borderRadius == null) return logo;
    return ClipRRect(borderRadius: borderRadius!, child: logo);
  }
}

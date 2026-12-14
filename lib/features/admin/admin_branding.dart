import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/branding.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import 'admin_core.dart';

/// App logo / branding module (v5.1.7 logo, v5.1.9 app name,
/// private Admin build only, SuperAdmin). Pick any image from
/// gallery or camera and apply it as the in-app logo for all users:
/// the file goes to Firebase Storage `branding/logo_<timestamp>.jpg`
/// and its URL to Firestore `appConfig/branding` (public read),
/// which every install streams through [brandingProvider]. The app
/// name is written to the same document (`appName`, merge) and
/// streams to every install the same way.
///
/// If the upload/write fails because server setup is not finished,
/// the logo and name are saved on this device only, clearly
/// labelled "This device only", and the app still shows them
/// in-app on this phone. Nothing is presented as live.

String _errorCode(Object e) => e is FirebaseException ? e.code : 'internal';

class AdminBrandingScreen extends ConsumerStatefulWidget {
  const AdminBrandingScreen({super.key});
  @override
  ConsumerState<AdminBrandingScreen> createState() => _AdminBrandingState();
}

class _AdminBrandingState extends ConsumerState<AdminBrandingScreen> {
  Uint8List? _picked;
  bool _saving = false;
  bool _resetting = false;
  bool _savingName = false;
  bool _resettingName = false;

  /// App-name field. Starts at the default and follows the live
  /// branding value until the admin types; typing stops the sync so
  /// a streamed update never overwrites an edit in progress.
  final _nameController = TextEditingController(text: kDefaultAppName);
  bool _nameEdited = false;
  String? _nameError;

  /// Last problem, shown in a card with its real Code: line.
  String? _error;

  /// Set when a save fell back to this device only.
  bool _savedLocalOnly = false;

  bool get _busy => _saving || _resetting || _savingName || _resettingName;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _refreshBranding() => ref.read(brandingRefreshProvider.notifier).state++;

  Future<void> _pick(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      setState(() {
        _picked = bytes;
        _error = null;
      });
    } catch (e) {
      logLoadError('admin branding pick', e);
      if (mounted) {
        setState(() => _error =
            'Could not open the image. Please check permission and try again.\n'
                'Code: ${_errorCode(e)}');
      }
    }
  }

  /// Keep the logo on this phone only, honestly labelled.
  Future<bool> _saveLocalOnly(Uint8List bytes) async {
    final ok = await BrandingLocalStore.saveBytes(bytes);
    if (!ok) {
      if (mounted) {
        setState(
            () => _error = 'This image is too large to save on this device. '
                'Please pick a smaller logo.\nCode: image-too-large');
      }
      return false;
    }
    _refreshBranding();
    return true;
  }

  Future<void> _save() async {
    final bytes = _picked;
    if (bytes == null || _busy) return;
    setState(() {
      _saving = true;
      _error = null;
      _savedLocalOnly = false;
    });
    try {
      if (!adminBackendReady) {
        // No server connected: save on this device only.
        if (await _saveLocalOnly(bytes) && mounted) {
          setState(() {
            _savedLocalOnly = true;
            _picked = null;
          });
          adminSnack(context,
              'Logo saved on this device only. It will go live for all users after server setup.');
        }
        return;
      }
      if (!await ensureStepUp(context) || !mounted) return;
      final ts = DateTime.now().millisecondsSinceEpoch;
      final ref0 = FirebaseStorage.instance.ref('branding/logo_$ts.jpg');
      await ref0.putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
      final url = await ref0.getDownloadURL();
      final user = FirebaseAuth.instance.currentUser;
      await FirebaseFirestore.instance
          .collection(kBrandingCollection)
          .doc(kBrandingDoc)
          .set({
        'logoUrl': url,
        'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': user?.email ?? user?.uid ?? 'admin',
      }, SetOptions(merge: true));
      await auditAdmin('branding_logo_change');
      // The live logo now wins everywhere; drop any local copy so this
      // phone cannot keep showing a stale local logo later.
      await BrandingLocalStore.clear();
      _refreshBranding();
      if (mounted) {
        setState(() => _picked = null);
        adminSnack(context,
            'Logo applied. The in-app logo now updates for all users.');
      }
    } catch (e) {
      logLoadError('admin branding save', e);
      // Backend unavailable / not set up yet: keep the logo working
      // on this device, labelled as such, and show the real cause.
      final localOk = await _saveLocalOnly(bytes);
      if (mounted) {
        setState(() {
          _savedLocalOnly = localOk;
          if (localOk) _picked = null;
          _error =
              'Could not save the logo for all users. Check the server setup '
              '(Storage and Firestore rules) and your connection.'
              '${localOk ? ' The logo is saved on this device only for now.' : ''}\n'
              'Code: ${_errorCode(e)}';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reset() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Reset to default logo?'),
        content: const Text(
            'The custom logo will be removed and the default app logo '
            'will show again for all users.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Reset logo')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _resetting = true;
      _error = null;
    });
    try {
      if (adminBackendReady) {
        if (!await ensureStepUp(context) || !mounted) return;
        final user = FirebaseAuth.instance.currentUser;
        await FirebaseFirestore.instance
            .collection(kBrandingCollection)
            .doc(kBrandingDoc)
            .set({
          'logoUrl': '',
          'updatedAt': FieldValue.serverTimestamp(),
          'updatedBy': user?.email ?? user?.uid ?? 'admin',
        }, SetOptions(merge: true));
        await auditAdmin('branding_logo_reset');
      }
      await BrandingLocalStore.clear();
      _refreshBranding();
      if (mounted) {
        setState(() {
          _picked = null;
          _savedLocalOnly = false;
        });
        adminSnack(
            context,
            adminBackendReady
                ? 'Default logo restored for all users.'
                : 'Logo cleared on this device. Default logo restored.');
      }
    } catch (e) {
      logLoadError('admin branding reset', e);
      // Still clear the on-device copy so this phone resets now.
      await BrandingLocalStore.clear();
      _refreshBranding();
      if (mounted) {
        setState(() => _error =
            'Could not reset the logo for all users. Check the server setup '
                'and your connection. This device now shows the default logo.\n'
                'Code: ${_errorCode(e)}');
      }
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  /// Live Firestore writer for the app name (merge, so the logo
  /// fields in the same document are untouched).
  Future<void> _writeNameRemote(String appName) async {
    final user = FirebaseAuth.instance.currentUser;
    await FirebaseFirestore.instance
        .collection(kBrandingCollection)
        .doc(kBrandingDoc)
        .set({
      'appName': appName,
      'updatedAt': FieldValue.serverTimestamp(),
      'updatedBy': user?.email ?? user?.uid ?? 'admin',
    }, SetOptions(merge: true));
  }

  Future<void> _saveName() async {
    if (_busy) return;
    final error = appNameError(_nameController.text);
    if (error != null) {
      setState(() => _nameError = error);
      return;
    }
    setState(() {
      _savingName = true;
      _error = null;
      _nameError = null;
      _savedLocalOnly = false;
    });
    try {
      if (adminBackendReady && (!await ensureStepUp(context) || !mounted)) {
        return;
      }
      final result = await saveBrandingAppName(
        rawName: _nameController.text,
        writeRemote: adminBackendReady ? _writeNameRemote : null,
      );
      if (result.isLive) await auditAdmin('branding_name_change');
      _refreshBranding();
      if (!mounted) return;
      setState(() {
        _nameController.text = result.appName;
        _nameEdited = false;
        _savedLocalOnly = !result.isLive && !result.isInvalid;
        if (result.error != null) {
          logLoadError('admin branding name save', result.error!);
          _error =
              'Could not save the app name for all users. Check the server '
              'setup (Firestore rules) and your connection. The name is '
              'saved on this device only for now.\n'
              'Code: ${_errorCode(result.error!)}';
        }
      });
      adminSnack(
          context,
          result.isLive
              ? 'App name applied. The in-app name now updates for all users.'
              : result.error == null
                  ? 'App name saved on this device only. It will go '
                      'live for all users after server setup.'
                  : 'App name saved on this device only for now.');
    } finally {
      if (mounted) setState(() => _savingName = false);
    }
  }

  Future<void> _resetName() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Reset to default app name?'),
        content: const Text('The custom app name will be removed and '
            '"$kDefaultAppName" will show again for all users.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Reset name')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _resettingName = true;
      _error = null;
      _nameError = null;
    });
    try {
      if (adminBackendReady && (!await ensureStepUp(context) || !mounted)) {
        return;
      }
      final result = await resetBrandingAppName(
        writeRemote: adminBackendReady ? _writeNameRemote : null,
      );
      if (result.isLive) await auditAdmin('branding_name_reset');
      _refreshBranding();
      if (!mounted) return;
      setState(() {
        _nameController.text = kDefaultAppName;
        _nameEdited = false;
        _savedLocalOnly = !result.isLive && result.error != null;
        if (result.error != null) {
          logLoadError('admin branding name reset', result.error!);
          _error = 'Could not reset the app name for all users. Check the '
              'server setup and your connection. This device now shows '
              'the default name.\nCode: ${_errorCode(result.error!)}';
        }
      });
      adminSnack(
          context,
          result.isLive
              ? 'Default app name restored for all users.'
              : result.error == null
                  ? 'App name cleared on this device. '
                      'Default name restored.'
                  : 'Default name restored on this device only.');
    } finally {
      if (mounted) setState(() => _resettingName = false);
    }
  }

  Widget _previewCard(BrandingConfig config) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            const Text('Current app logo',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 14),
            Container(
              width: 160,
              height: 160,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.border),
              ),
              child: const BrandingLogo(size: 136),
            ),
            const SizedBox(height: 12),
            Text(config.appName,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            const SizedBox(height: 4),
            Text(
                config.appNameSource == BrandingNameSource.remote
                    ? 'Live name for all users'
                    : config.appNameSource == BrandingNameSource.defaultName
                        ? 'Default app name'
                        : 'Saved on this device only',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            Text(
                config.source == BrandingLogoSource.remote
                    ? 'Live logo for all users'
                    : config.source == BrandingLogoSource.defaultAsset
                        ? 'Default app logo'
                        : 'Saved on this device only',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    // Keep the name field on the live value until the admin types.
    ref.listen(brandingProvider, (_, next) {
      final name = next.valueOrNull?.appName;
      if (!_nameEdited && name != null && _nameController.text != name) {
        _nameController.text = name;
      }
    });
    final config =
        ref.watch(brandingProvider).valueOrNull ?? BrandingConfig.defaultConfig;
    final previewName = _nameEdited
        ? (normalizeAppName(_nameController.text) ??
            _nameController.text.trim())
        : config.appName;
    final localOnly = !adminBackendReady || _savedLocalOnly;
    return AdminGate(
      module: 'settings',
      superAdminOnly: true,
      builder: (context) => Scaffold(
        appBar: adminBar(context, 'App logo / Branding',
            subtitle: 'SuperAdmin', showBack: true),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (localOnly) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF8E6),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE8C877)),
              ),
              child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline,
                        size: 20, color: Color(0xFF9A6B00)),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'This device only: server setup is not '
                        'complete, so a logo or app name saved here shows '
                        'in the app on this phone only. After server '
                        'setup, saving here updates them for all users.',
                        style: TextStyle(fontSize: 13, height: 1.4),
                      ),
                    ),
                  ]),
            ),
            const SizedBox(height: 14),
          ],
          _previewCard(config),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFDECEA),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFF2B8B2)),
              ),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.error_outline,
                    size: 20, color: AppColors.danger),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(_error!,
                      style: const TextStyle(fontSize: 13, height: 1.4)),
                ),
                TextButton(
                  onPressed: () {
                    setState(() => _error = null);
                    _refreshBranding();
                  },
                  child: const Text('Refresh'),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 20),
          const Text('App name',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 6),
          const Text(
            'This name shows on the welcome, login, home and '
            'about/settings screens.',
            style: TextStyle(color: AppColors.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('brandingAppNameField'),
            controller: _nameController,
            enabled: !_busy,
            maxLength: kMaxAppNameLength,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: 'App name',
              hintText: kDefaultAppName,
              helperText:
                  '$kMinAppNameLength to $kMaxAppNameLength characters.',
              errorText: _nameError,
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {
              _nameEdited = true;
              _nameError = null;
            }),
            onSubmitted: (_) => _saveName(),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                const Text('Live preview',
                    style:
                        TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 14),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const BrandingLogo(size: 48),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      previewName.isEmpty ? kDefaultAppName : previewName,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 20),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                Text(
                  _nameEdited
                      ? 'Preview only. This is not saved yet.'
                      : config.appNameSource == BrandingNameSource.remote
                          ? 'Live name for all users'
                          : config.appNameSource ==
                                  BrandingNameSource.defaultName
                              ? 'Default app name'
                              : 'Saved on this device only',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          PrimaryButton(
            key: const Key('brandingSaveAppName'),
            label: 'Save app name',
            trailing: Icons.check_circle_outline,
            loading: _savingName,
            onPressed: _busy ? null : _saveName,
          ),
          const SizedBox(height: 10),
          OutlineButtonX(
            key: const Key('brandingResetAppName'),
            label:
                _resettingName ? 'Resetting...' : 'Reset to default app name',
            icon: Icons.restart_alt_outlined,
            onPressed: _busy ? null : _resetName,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.tint,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 20, color: AppColors.primary),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'The in-app name changes instantly for all users '
                      'when the backend is live. The phone home-screen '
                      'label changes only with a new APK build.',
                      style: TextStyle(fontSize: 13, height: 1.4),
                    ),
                  ),
                ]),
          ),
          const SizedBox(height: 20),
          const Text('Choose a new logo',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 6),
          const Text(
            'Pick any image. A square logo with a plain background '
            'looks best on the welcome, login and home screens.',
            style: TextStyle(color: AppColors.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 12),
          OutlineButtonX(
            label: 'Choose from gallery',
            icon: Icons.photo_library_outlined,
            onPressed: _busy ? null : () => _pick(ImageSource.gallery),
          ),
          const SizedBox(height: 10),
          OutlineButtonX(
            label: 'Take photo with camera',
            icon: Icons.camera_alt_outlined,
            onPressed: _busy ? null : () => _pick(ImageSource.camera),
          ),
          if (_picked != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(children: [
                  const Text('New logo preview',
                      style:
                          TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 14),
                  Container(
                    width: 160,
                    height: 160,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Image.memory(_picked!, fit: BoxFit.contain),
                  ),
                  const SizedBox(height: 8),
                  const Text('This is not applied yet.',
                      style: TextStyle(color: AppColors.textSecondary)),
                ]),
              ),
            ),
          ],
          const SizedBox(height: 18),
          PrimaryButton(
            label: 'Save and apply logo',
            trailing: Icons.check_circle_outline,
            loading: _saving,
            onPressed: (_picked == null || _busy) ? null : _save,
          ),
          const SizedBox(height: 10),
          OutlineButtonX(
            label: _resetting ? 'Resetting...' : 'Reset to default logo',
            icon: Icons.restart_alt_outlined,
            onPressed: _busy ? null : _reset,
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.tint,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 20, color: AppColors.primary),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'The in-app logo updates for all users immediately. '
                      'The home-screen launcher icon changes only with a '
                      'new app release.',
                      style: TextStyle(fontSize: 13, height: 1.4),
                    ),
                  ),
                ]),
          ),
        ]),
        bottomNavigationBar: const AdminNav(index: 4),
      ),
    );
  }
}

import '../../core/branding.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app_config.dart';
import '../../core/data/providers.dart';
import '../../core/models/models.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/connection_status.dart';
import '../../core/widgets/states.dart';
import '../../core/widgets/widgets.dart';
import '../home/home_screens.dart' show WorkerCard;
import 'local_profile.dart';

export 'local_profile.dart';

/// Heart toggle used on worker cards/profile.
class FavouriteButton extends StatelessWidget {
  const FavouriteButton({super.key, required this.workerId});
  final String workerId;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: LocalProfile.instance,
        builder: (_, __) {
          final fav = LocalProfile.instance.isFavourite(workerId);
          return IconButton(
            tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
            icon: Icon(fav ? Icons.favorite : Icons.favorite_border,
                color: fav ? Colors.red : AppColors.textSecondary),
            onPressed: () async {
              await LocalProfile.instance.toggleFavourite(workerId);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(fav
                        ? 'Removed from favourites.'
                        : 'Added to favourite workers.')));
              }
            },
          );
        },
      );
}

/// Edit profile: photo (gallery/camera), name, bio, city.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});
  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileState();
}

class _EditProfileState extends ConsumerState<EditProfileScreen> {
  final _name = TextEditingController();
  final _bio = TextEditingController();
  final _city = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final lp = LocalProfile.instance;
    // Pull the account photo/profile from the server (other device).
    lp.syncWithFirestore();
    lp.ensureLoaded().then((_) {
      if (!mounted) return;
      final profile = ref.read(myProfileProvider).valueOrNull;
      _name.text =
          lp.name.isNotEmpty ? lp.name : (profile?['name'] as String? ?? '');
      _bio.text = lp.bio;
      _city.text = lp.city;
      setState(() {});
    });
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(
          source: source, maxWidth: 1024, maxHeight: 1024, imageQuality: 90);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      // Compressed on the phone to a capped JPEG so it can sync
      // inside Firestore on any device (v5.1.11).
      final ok = await LocalProfile.instance.setPhotoFromBytes(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(ok
              ? 'Profile photo added. Tap Save to sync it to your account.'
              : 'That file is not a readable photo. Please choose '
                  'another image.\nCode: invalid-image')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Could not add the photo. Please check permission.\nCode: $e')));
      }
    }
  }

  void _photoSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose a photo from gallery'),
            onTap: () {
              Navigator.pop(sheet);
              _pickPhoto(ImageSource.gallery);
            },
          ),
          ListTile(
            leading: const Icon(Icons.camera_alt_outlined),
            title: const Text('Take a photo with camera'),
            onTap: () {
              Navigator.pop(sheet);
              _pickPhoto(ImageSource.camera);
            },
          ),
          if (LocalProfile.instance.hasPhoto)
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Remove photo'),
              onTap: () async {
                Navigator.pop(sheet);
                await LocalProfile.instance.clearPhoto();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text(
                          'Photo removed. Tap Save to sync the removal.')));
                }
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _save() async {
    if (_name.text.trim().length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Please enter a name of at least 3 characters.')));
      return;
    }
    setState(() => _saving = true);
    final lp = LocalProfile.instance;
    lp.name = _name.text.trim();
    lp.bio = _bio.text.trim();
    lp.city = _city.text.trim();
    await lp.save();
    var synced = false;
    var syncCode = 'not-signed-in';
    try {
      final user = firebaseReady ? FirebaseAuth.instance.currentUser : null;
      if (user != null) {
        // The photo syncs inside Firestore as capped base64 JPEG
        // (users/{uid}.photoData, '' when removed) — no Storage
        // needed, so it reaches every device incl. the Admin phone.
        final fields = <String, dynamic>{
          'name': lp.name,
          'bio': lp.bio,
          'city': lp.city,
          'photoData': lp.photoData ?? '',
          'photoUrl': lp.photoUrl ?? '',
        };
        final docRef =
            FirebaseFirestore.instance.collection('users').doc(user.uid);
        try {
          await docRef.update(fields);
        } on FirebaseException catch (e) {
          if (e.code != 'not-found') rethrow;
          // No profile document yet (e.g. the owner Admin account):
          // create a complete minimal one. Only verified contact
          // values are written, exactly as firestore.rules requires.
          await docRef.set({
            ...fields,
            'email': user.emailVerified ? (user.email ?? '') : '',
            'mobile': user.phoneNumber ?? '',
            'emailVerified': user.emailVerified,
            'phoneVerified': user.phoneNumber != null,
            'roles': ['customer'],
            'status': 'active',
            'createdAt': FieldValue.serverTimestamp(),
          });
        }
        await lp.mirrorPhotoToWorkerDoc();
        synced = true;
        ref.invalidate(myProfileProvider);
      }
    } on FirebaseException catch (e) {
      syncCode = e.code;
      logLoadError('edit profile sync', e);
    } catch (e) {
      syncCode = 'unknown';
      logLoadError('edit profile sync', e);
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(synced
            ? 'Profile saved and synced to your account.'
            : 'Profile saved on this phone. Server sync is still '
                'pending.\nCode: $syncCode')));
    if (Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/profile'),
            title: const Text('Edit profile')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Center(
            child: Stack(children: [
              ProfileAvatar(name: _name.text, radius: 52),
              Positioned(
                right: 0,
                bottom: 0,
                child: Material(
                  color: AppColors.primary,
                  shape: const CircleBorder(),
                  child: IconButton(
                    icon: const Icon(Icons.camera_alt,
                        color: Colors.white, size: 20),
                    tooltip: 'Change profile photo',
                    onPressed: _photoSheet,
                  ),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton.icon(
              onPressed: _photoSheet,
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('Add profile photo'),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Display name',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          const SizedBox(height: 6),
          AppField(
              controller: _name, hint: 'Your name', icon: Icons.person_outline),
          const SizedBox(height: 14),
          const Text('Bio',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          const SizedBox(height: 6),
          AppField(
              controller: _bio,
              hint: 'For example: Looking for skilled help at home',
              icon: Icons.info_outline),
          const SizedBox(height: 14),
          const Text('City',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          const SizedBox(height: 6),
          AppField(
              controller: _city,
              hint: 'For example: Islamabad',
              icon: Icons.location_city_outlined),
          const SizedBox(height: 22),
          PrimaryButton(
              label: 'Save profile', loading: _saving, onPressed: _save),
        ]),
      );
}

/// Saved addresses: add (map picker / manual), edit label, delete, use.
class SavedAddressesScreen extends ConsumerStatefulWidget {
  const SavedAddressesScreen({super.key});
  @override
  ConsumerState<SavedAddressesScreen> createState() => _SavedAddressesState();
}

class _SavedAddressesState extends ConsumerState<SavedAddressesScreen> {
  @override
  void initState() {
    super.initState();
    LocalProfile.instance.syncWithFirestore();
  }

  Future<void> _addManual() async {
    final label = TextEditingController();
    final address = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('New address'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: label,
              decoration: const InputDecoration(
                  labelText: 'Label (Home / Work / Other)')),
          TextField(
              controller: address,
              decoration: const InputDecoration(labelText: 'Full address')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (ok == true && address.text.trim().isNotEmpty) {
      LocalProfile.instance.addresses.add({
        'label': label.text.trim().isEmpty ? 'Home' : label.text.trim(),
        'address': address.text.trim(),
      });
      await LocalProfile.instance.syncAddresses();
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = ref.watch(selectedLocationProvider);
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/profile'),
          title: const Text('Saved addresses')),
      body: ListenableBuilder(
        listenable: LocalProfile.instance,
        builder: (_, __) {
          final addresses = LocalProfile.instance.addresses;
          return ListView(padding: const EdgeInsets.all(16), children: [
            if (loc != null && loc.areaLabel.isNotEmpty)
              Card(
                child: ListTile(
                  leading:
                      const Icon(Icons.my_location, color: AppColors.primary),
                  title: Text(loc.areaLabel),
                  subtitle: Text(
                      loc.address.isEmpty ? 'Selected location' : loc.address),
                  trailing: TextButton(
                    child: const Text('Save'),
                    onPressed: () async {
                      LocalProfile.instance.addresses.add({
                        'label': 'Home',
                        'address':
                            loc.address.isEmpty ? loc.areaLabel : loc.address,
                        'lat': '${loc.lat}',
                        'lng': '${loc.lng}',
                      });
                      await LocalProfile.instance.syncAddresses();
                    },
                  ),
                ),
              ),
            if (addresses.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: Column(children: [
                  Icon(Icons.place_outlined,
                      size: 48, color: AppColors.textSecondary),
                  SizedBox(height: 12),
                  Text(
                      'No saved addresses yet.\nPick a place on the map or '
                      'add one by typing it.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary)),
                ]),
              ),
            for (var i = 0; i < addresses.length; i++)
              Card(
                child: ListTile(
                  leading: Icon(
                      addresses[i]['label'] == 'Work'
                          ? Icons.work_outline
                          : Icons.home_outlined,
                      color: AppColors.primary),
                  title: Text(addresses[i]['label'] ?? 'Home'),
                  subtitle: Text(addresses[i]['address'] ?? ''),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    tooltip: 'Delete',
                    onPressed: () async {
                      LocalProfile.instance.addresses.removeAt(i);
                      await LocalProfile.instance.syncAddresses();
                    },
                  ),
                  onTap: () {
                    final lat = double.tryParse(addresses[i]['lat'] ?? '');
                    final lng = double.tryParse(addresses[i]['lng'] ?? '');
                    if (lat != null && lng != null) {
                      ref.read(selectedLocationProvider.notifier).state =
                          LocationPoint(
                              lat: lat,
                              lng: lng,
                              address: addresses[i]['address'] ?? '',
                              areaLabel: addresses[i]['label'] ?? '');
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('This address is now selected.')));
                    }
                  },
                ),
              ),
            const SizedBox(height: 16),
            PrimaryButton(
              label: 'Add address from map',
              trailing: Icons.map_outlined,
              onPressed: () =>
                  context.push('/location-picker?returnTo=/saved-addresses'),
            ),
            const SizedBox(height: 10),
            OutlineButtonX(
              label: 'Type address manually',
              icon: Icons.edit_outlined,
              onPressed: _addManual,
            ),
          ]);
        },
      ),
    );
  }
}

/// Favourite workers list.
class FavouritesScreen extends ConsumerWidget {
  const FavouritesScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Firestore favourites merge in on entry (guarded per account).
    LocalProfile.instance.syncWithFirestore();
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/profile'),
          title: const Text('Favourite workers')),
      body: ListenableBuilder(
        listenable: LocalProfile.instance,
        builder: (_, __) {
          final real =
              ref.watch(workersProvider('All')).valueOrNull ?? const <Worker>[];
          final byId = <String, Worker>{
            for (final w in real) w.id: w,
          };
          final favs = LocalProfile.instance.favourites
              .map((id) => byId[id])
              .whereType<Worker>()
              .toList();
          if (favs.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.favorite_border,
                      size: 52, color: AppColors.textSecondary),
                  const SizedBox(height: 12),
                  const Text(
                      'No favourite workers yet.\nTap the heart button on a '
                      'worker profile to add one.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary)),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 220,
                    child: PrimaryButton(
                        label: 'Browse workers',
                        onPressed: () => context.go('/search')),
                  ),
                ]),
              ),
            );
          }
          return ListView(padding: const EdgeInsets.all(16), children: [
            for (final w in favs)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: WorkerCard(w: w),
              ),
          ]);
        },
      ),
    );
  }
}

/// Settings.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lp = LocalProfile.instance;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/profile'),
          title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: lp,
        builder: (_, __) =>
            ListView(padding: const EdgeInsets.all(16), children: [
          const ConnectionStatusCard(),
          const SizedBox(height: 10),
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.language, color: AppColors.primary),
            title: Text('Language'),
            subtitle: Text('English'),
          ),
          const SizedBox(height: 20),
          const Text('Notifications',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          SwitchListTile(
            title: const Text('New offers'),
            value: lp.notifyOffers,
            onChanged: (v) async {
              lp.notifyOffers = v;
              await lp.syncNotificationPrefs();
            },
          ),
          SwitchListTile(
            title: const Text('Chat messages'),
            value: lp.notifyChat,
            onChanged: (v) async {
              lp.notifyChat = v;
              await lp.syncNotificationPrefs();
            },
          ),
          SwitchListTile(
            title: const Text('Booking updates'),
            value: lp.notifyBookings,
            onChanged: (v) async {
              lp.notifyBookings = v;
              await lp.syncNotificationPrefs();
            },
          ),
          const Divider(height: 32),
          Card(
            child: ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete my account',
                  style: TextStyle(color: Colors.red)),
              subtitle: const Text(
                  'Permanently delete your account and profile data'),
              onTap: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: const Text('Delete your account?'),
                    content:
                        const Text('This cannot be undone. Your profile, saved '
                            'addresses and favourites will be deleted.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog, false),
                          child: const Text('Cancel')),
                      FilledButton(
                          style: FilledButton.styleFrom(
                              backgroundColor: Colors.red),
                          onPressed: () => Navigator.pop(dialog, true),
                          child: const Text('Delete')),
                    ],
                  ),
                );
                if (ok != true || !context.mounted) return;
                try {
                  final user = FirebaseAuth.instance.currentUser;
                  if (user != null) {
                    await FirebaseFirestore.instance
                        .collection('users')
                        .doc(user.uid)
                        .delete()
                        .catchError((_) {});
                    await user.delete();
                  }
                  await lp.resetForTest();
                  if (context.mounted) context.go('/');
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content:
                            Text('Could not delete your account. Please log in '
                                'again and try once more.\nCode: $e')));
                  }
                }
              },
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading:
                  const Icon(Icons.support_agent, color: AppColors.primary),
              title: const Text('Help and support'),
              subtitle: const Text(
                  'Call or WhatsApp ${AppConfig.supportPhoneDisplay}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/help'),
            ),
          ),
          const SizedBox(height: 24),
          const Center(child: BrandingLogo(size: 64)),
          const SizedBox(height: 8),
          const Center(
              child: BrandingAppName(
                  suffix: ' · ${AppConfig.versionLabel}',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary))),
        ]),
      ),
    );
  }
}

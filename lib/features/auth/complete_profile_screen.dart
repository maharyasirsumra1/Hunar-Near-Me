import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/data/categories.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/widgets.dart';
import 'auth_repository.dart';
import 'profile_sync.dart';

/// Finishes registration for a verified account that has no profile
/// yet (e.g. e-mail verified after logging back in). Name + role are
/// collected here; the profile records whichever contact is verified.
class CompleteProfileScreen extends ConsumerStatefulWidget {
  const CompleteProfileScreen({super.key});
  @override
  ConsumerState<CompleteProfileScreen> createState() => _CompleteProfileState();
}

class _CompleteProfileState extends ConsumerState<CompleteProfileScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  int _role = 0; // 0 customer, 1 worker
  String? _trade;
  bool _busy = false;
  String? _error;

  bool get _worker => _role == 1;

  @override
  void initState() {
    super.initState();
    // Resumable registration: prefill a queued profile if one exists.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final pending = await ref.read(authRepoProvider).pendingProfile();
      if (!mounted || pending == null) return;
      setState(() {
        _name.text = pending.name;
        _role = pending.role == 'worker' ? 1 : 0;
        _trade = pending.trade;
      });
    });
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final repo = ref.read(authRepoProvider);
      final outcome = await repo.createOrQueueProfile(
          name: _name.text.trim(),
          role: _worker ? 'worker' : 'customer',
          trade: _trade);
      if (!mounted) return;
      if (outcome == ProfileCreateOutcome.queued) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Account verified ✓ Profile sync pending'
                '${repo.lastProfileErrorCode == null ? '' : ' (Code: ${repo.lastProfileErrorCode})'}'
                '')));
        context.go('/home');
        return;
      }
      context.go(_worker ? '/worker/profile' : '/location-picker');
    } catch (e) {
      if (mounted) setState(() => _error = describeProfileError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            leading: const AppBackButton(fallback: '/home'),
            title: const Text('Complete your profile',
                style: TextStyle(fontWeight: FontWeight.w700))),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _form,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Complete your profile',
                      style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryPressed)),
                  const Text('Add your name and choose how you are joining.',
                      style: TextStyle(color: AppColors.textSecondary)),
                  const SizedBox(height: 16),
                  if (_error != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                          color: const Color(0xFFFDECEC),
                          borderRadius: BorderRadius.circular(12)),
                      child: Text(_error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 12.5)),
                    ),
                    const SizedBox(height: 12),
                  ],
                  const Text('Full Name',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 6),
                  AppField(
                      controller: _name,
                      hint: 'Enter your full name',
                      icon: Icons.person_outline,
                      validator: (v) => (v ?? '').trim().length < 3
                          ? 'Enter your full name'
                          : null),
                  const SizedBox(height: 16),
                  const Text('I am joining as',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  MethodChoice(
                    selected: _role,
                    onChanged: (i) => setState(() => _role = i),
                    options: const [
                      (Icons.person_outline, 'Customer', 'I need a service'),
                      (
                        Icons.engineering_outlined,
                        'Worker',
                        'I offer a service'
                      ),
                    ],
                  ),
                  if (_worker) ...[
                    const SizedBox(height: 16),
                    const Text('Select Your Main Profession',
                        style: TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _trade,
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.work_outline,
                              color: AppColors.textSecondary),
                          hintText: 'Choose your profession'),
                      items: [
                        for (final c in fallbackCategories
                            .where((c) => c.name != 'More'))
                          DropdownMenuItem(value: c.name, child: Text(c.name))
                      ],
                      onChanged: (v) => setState(() => _trade = v),
                      validator: (v) =>
                          v == null ? 'Choose your profession' : null,
                    ),
                  ],
                  const SizedBox(height: 20),
                  PrimaryButton(
                      label: 'Continue',
                      trailing: Icons.arrow_forward,
                      loading: _busy,
                      onPressed: _submit),
                ]),
          ),
        ),
      );
}

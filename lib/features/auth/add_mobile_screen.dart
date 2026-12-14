import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/widgets.dart';
import 'auth_repository.dart';
import 'phone_auth.dart';
import 'profile_sync.dart';
import 'verify_email_screen.dart' show emailServiceProvider;

/// Add / change the mobile number on the signed-in account (Profile).
/// The number is verified by SMS OTP and linked to the same account —
/// e-mail-first users gain a verified mobile, no second account.
class AddMobileScreen extends ConsumerStatefulWidget {
  const AddMobileScreen({super.key});
  @override
  ConsumerState<AddMobileScreen> createState() => _AddMobileState();
}

class _AddMobileState extends ConsumerState<AddMobileScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _sent = false;
  bool _done = false;
  bool _busy = false;
  String? _error;
  int _left = 0;
  DateTime? _deadline;
  Timer? _timer;

  AuthRepository get _repo => ref.read(authRepoProvider);
  String? get _current => ref.read(emailServiceProvider).accountPhone;

  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  /// Deadline-based countdown (wall clock each tick; never sticks,
  /// even if the browser throttles timers in a background tab).
  void _startTimer() {
    _deadline = DateTime.now().add(const Duration(seconds: 60));
    _left = 60;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final secs = _deadline!.difference(DateTime.now()).inSeconds;
      final next = secs <= 0 ? 0 : secs;
      if (next != _left) setState(() => _left = next);
      if (next == 0) t.cancel();
    });
  }

  Future<void> _send() async {
    if (!PhoneNumbers.isValid(_phone.text)) {
      setState(() => _error = 'Enter a valid Pakistani mobile number.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    await _repo.sendOtpForLink(_phone.text, onSent: () {
      if (!mounted) return;
      setState(() {
        _sent = true;
        _busy = false;
      });
      _startTimer();
    }, onError: (m) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = m;
      });
    }, onAutoCredential: (credential) async {
      // Android verified the number itself; link it directly.
      try {
        await _repo.linkPhoneWithCredential(credential, _phone.text);
        if (mounted) {
          setState(() {
            _done = true;
            _busy = false;
          });
        }
      } on FirebaseAuthException catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = '${mapPhoneLinkError(e.code, e.message)}\nCode: ${e.code}';
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _busy = false;
            _error = describeProfileError(e);
          });
        }
      }
    });
  }

  Future<void> _link() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _repo.linkPhoneWithCode(_code.text, _phone.text);
      if (mounted) setState(() => _done = true);
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => _error = mapPhoneLinkError(e.code, e.message));
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeProfileError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final changing = _current != null;
    return Scaffold(
      appBar: AppBar(
          leading: const AppBackButton(fallback: '/profile'),
          title: Text(changing ? 'Change mobile number' : 'Add mobile number',
              style: const TextStyle(fontWeight: FontWeight.w700))),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const CircleAvatar(
              radius: 40,
              backgroundColor: AppColors.tint,
              child: Icon(Icons.phone_android,
                  size: 36, color: AppColors.primary)),
          const SizedBox(height: 14),
          Text(changing ? 'Change mobile number' : 'Add mobile number',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryPressed)),
          const Text('Link a verified mobile number to this account',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: AppColors.textSecondary)),
          const SizedBox(height: 10),
          Text(
              changing
                  ? 'Current number: ${PhoneNumbers.masked(_current!)}. '
                      'Verify a new number by SMS code to replace it.'
                  : 'Verify your mobile number by SMS code and link it to '
                      'this account. You can then also use it for '
                      'password reset.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 13)),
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
          if (_done) ...[
            const Icon(Icons.verified, size: 44, color: AppColors.primary),
            const SizedBox(height: 8),
            const Text('Mobile number verified',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            Text(PhoneNumbers.masked(_phone.text),
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 16),
            PrimaryButton(
                label: 'Back to profile',
                trailing: Icons.arrow_forward,
                onPressed: () =>
                    context.canPop() ? context.pop() : context.go('/profile')),
          ] else ...[
            const Text('Mobile Number',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 6),
            AppField(controller: _phone, hint: '3XX XXXXXXX', phone: true),
            const SizedBox(height: 14),
            if (!_sent)
              PrimaryButton(
                  label: 'Send SMS code',
                  trailing: Icons.sms_outlined,
                  loading: _busy,
                  onPressed: _send)
            else ...[
              Text('Code sent to ${PhoneNumbers.masked(_phone.text)}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              AppField(
                  controller: _code,
                  hint: '6-digit code',
                  icon: Icons.pin_outlined,
                  keyboard: TextInputType.number),
              const SizedBox(height: 8),
              if (_left > 0)
                Text('Resend in 00:${_left.toString().padLeft(2, '0')}',
                    style: const TextStyle(color: AppColors.textSecondary))
              else
                TextButton(
                    onPressed: _busy ? null : _send,
                    child: const Text('Resend code')),
              const SizedBox(height: 8),
              PrimaryButton(
                  label: 'Verify & link',
                  trailing: Icons.link,
                  loading: _busy,
                  onPressed: _link),
            ],
          ],
        ]),
      ),
    );
  }
}

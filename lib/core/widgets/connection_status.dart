import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/providers.dart';
import '../theme/app_colors.dart';

/// Honest live-connection indicator for Profile and Settings (v5.1.8).
///
/// Driven by [connectionStatusProvider], which makes a real server-only
/// Firestore read: "Connected to live server" is shown only when the
/// server actually answered, otherwise "Offline" with the reason.
class ConnectionStatusCard extends ConsumerWidget {
  const ConnectionStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(connectionStatusProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: status.when(
          loading: () => const Row(children: [
            SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.4)),
            SizedBox(width: 12),
            Expanded(
              child: Text('Checking live connection…',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
          error: (e, _) => _row(
            ref,
            connected: false,
            headline: 'Offline',
            subtitle: 'The live connection could not be checked.',
            detail: '$e',
          ),
          data: (s) => _row(
            ref,
            connected: s.isConnected,
            headline: s.headline,
            subtitle: s.subtitle,
            detail: s.detail,
          ),
        ),
      ),
    );
  }

  Widget _row(
    WidgetRef ref, {
    required bool connected,
    required String headline,
    required String subtitle,
    required String detail,
  }) =>
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(connected ? Icons.cloud_done : Icons.cloud_off,
            color:
                connected ? const Color(0xFF1FA45F) : const Color(0xFF9A6B00),
            size: 26),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(headline,
                style:
                    const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(subtitle,
                style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                    height: 1.4)),
            if (detail.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(detail,
                  style: const TextStyle(
                      color: AppColors.textSecondary, fontSize: 11.5)),
            ],
          ]),
        ),
      ]);
}

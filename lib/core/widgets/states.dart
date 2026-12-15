import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Shared list states (v5.1.12): real data or a clean empty state.
/// Only real registered users and workers are ever shown. When the
/// server has nothing (or cannot be reached) the screen says so
/// plainly with a real next action; nothing sample or placeholder is
/// rendered instead, and there are no retry banners/buttons — live
/// streams recover on their own when the connection returns.

void logLoadError(String where, Object error) {
  if (kDebugMode) debugPrint('[$where] load failed: $error');
}

/// Friendly label for a load failure; raw codes are never shown.
String describeLoadError(Object error) {
  if (error is FirebaseException) {
    return switch (error.code) {
      'permission-denied' => 'You do not have access to this yet.',
      'unavailable' ||
      'deadline-exceeded' =>
        'Could not reach the server. Check your connection.',
      _ => 'Something went wrong. Please try again.',
    };
  }
  return 'Something went wrong. Please try again.';
}

/// Legacy no-op for older call sites outside this scope; renders
/// nothing. Remove call sites rather than using it.
class DemoBadge extends StatelessWidget {
  const DemoBadge({super.key});
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Plain notice banner. [onRetry] is accepted for source
/// compatibility but never rendered.
class InfoBanner extends StatelessWidget {
  const InfoBanner({
    super.key,
    required this.message,
    this.onRetry,
    this.icon = Icons.info_outline,
    this.margin = const EdgeInsets.fromLTRB(16, 12, 16, 8),
  });
  final String message;
  final VoidCallback? onRetry;
  final IconData icon;
  final EdgeInsets margin;
  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: const Color(0xFFFFF8E6),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE8C877))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 20, color: const Color(0xFF9A6B00)),
          const SizedBox(width: 10),
          Expanded(
              child: Text(message,
                  style: const TextStyle(fontSize: 13, height: 1.4))),
        ]),
      );
}

/// Legacy no-op for older call sites outside this scope.
class DemoBanner extends StatelessWidget {
  const DemoBanner({super.key, this.onRetry, this.message});
  final VoidCallback? onRetry;
  final String? message;
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Legacy no-op for older call sites outside this scope.
class DemoSectionHeader extends StatelessWidget {
  const DemoSectionHeader({super.key, this.compact = false});
  final bool compact;
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Workers section when there are no live workers to show.
/// [connected] true: server answered, none approved for this
/// category/area yet. False: server unreachable / read failed
/// ([errorLabel] carries the code). [onRetry] never rendered.
class NoLiveWorkersCard extends StatelessWidget {
  const NoLiveWorkersCard({
    super.key,
    required this.connected,
    this.category = 'All',
    this.errorLabel,
    this.onPostRequest,
    this.onBecomeWorker,
    this.onRetry,
    this.compact = false,
  });
  final bool connected;
  final String category;
  final String? errorLabel;
  final VoidCallback? onPostRequest, onBecomeWorker, onRetry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scope = category == 'All' ? '' : ' for $category';
    return Container(
      margin:
          compact ? EdgeInsets.zero : const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
              size: 22, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                connected ? 'No workers yet' : 'Workers could not be loaded',
                style: const TextStyle(
                    fontSize: 15.5, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 8),
        Text(
          connected
              ? 'No approved workers are listed$scope near you yet. '
                  'Post a request and registered workers can send you '
                  'offers, or join as a worker yourself.'
              : 'The server could not be reached, so workers cannot '
                  'be shown right now. They will appear here when the '
                  'connection returns.',
          style: const TextStyle(
              color: AppColors.textSecondary, fontSize: 13, height: 1.45),
        ),
        if (errorLabel != null) ...[
          const SizedBox(height: 6),
          Text(errorLabel!,
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 12)),
        ],
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 10, children: [
          if (onPostRequest != null)
            FilledButton.icon(
                onPressed: onPostRequest,
                icon: const Icon(Icons.post_add_outlined, size: 18),
                label: const Text('Post a request')),
          if (onBecomeWorker != null)
            OutlinedButton.icon(
                onPressed: onBecomeWorker,
                icon: const Icon(Icons.handyman_outlined, size: 18),
                label: const Text('Become a worker')),
        ]),
      ]),
    );
  }
}

/// Friendly empty state with a next action — never an error.
/// [demoLabel]/[onDemo] accepted for source compatibility, never
/// rendered.
class FriendlyEmpty extends StatelessWidget {
  const FriendlyEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
    this.demoLabel,
    this.onDemo,
  });
  final IconData icon;
  final String title, subtitle;
  final String? actionLabel, demoLabel;
  final VoidCallback? onAction, onDemo;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 84,
              height: 84,
              decoration: const BoxDecoration(
                  color: AppColors.tint, shape: BoxShape.circle),
              child: Icon(icon, size: 40, color: AppColors.primary),
            ),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppColors.textSecondary, height: 1.4)),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FilledButton.icon(
                  onPressed: onAction,
                  icon: const Icon(Icons.arrow_forward, size: 18),
                  label: Text(actionLabel!)),
            ],
          ]),
        ),
      );
}

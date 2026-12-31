import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show kReleaseMode, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../router/app_router.dart';
import '../services/sync_service.dart';

/// Emits `true` if network connectivity (wifi/mobile/ethernet) is active, `false` otherwise.
final isOnlineProvider = StreamProvider<bool>((ref) {
  return Connectivity().onConnectivityChanged.map((results) {
    return results.any((r) =>
        r == ConnectivityResult.mobile ||
        r == ConnectivityResult.wifi ||
        r == ConnectivityResult.ethernet);
  });
});

/// Subtle offline status banner shown when the device loses internet connectivity.
class OfflineBanner extends ConsumerWidget {
  final Widget child;

  /// Sync/backup status strips ("Backing up…", "Not backed up • …") are hidden
  /// from end users in production release builds while background sync still
  /// runs normally.
  @visibleForTesting
  static bool showBackupBannersForMode({required bool isReleaseMode}) =>
      !isReleaseMode;

  const OfflineBanner({
    super.key,
    required this.child,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Load the persisted last-sync timestamp once so health is accurate on
    // a cold start rather than defaulting to "never synced".
    ref.watch(lastSyncBootstrapProvider);

    final isOffline = ref.watch(isOnlineProvider).valueOrNull == false;
    final health = ref.watch(syncHealthProvider);
    final stuck = ref.watch(stuckSyncCountProvider).valueOrNull ?? 0;
    final rejections = ref.watch(syncRejectionsProvider);

    final showBackupBanners =
        showBackupBannersForMode(isReleaseMode: kReleaseMode);
    final isStale = showBackupBanners && health == SyncHealth.stale;
    _BannerSpec? spec;
    if (isStale) {
      // Surface the exact rejection reason or stuck-item prompt so errors are never silent.
      final bannerText = rejections.isNotEmpty
          ? 'Not backed up • ${rejections.first.reason}'
          : stuck > 0
              ? 'Not backed up • $stuck change(s) failed sync (tap to fix)'
              : 'Not backed up • Your data is only on this phone';
      spec = _BannerSpec(
        color: Colors.red.shade700,
        icon: Icons.warning_amber_rounded,
        text: bannerText,
        showFixAction: true,
      );
    } else if (isOffline) {
      spec = _BannerSpec(
        color: Colors.amber.shade800,
        icon: Icons.cloud_off_rounded,
        text: 'Working Offline • Changes will sync when you reconnect',
      );
    } else if (showBackupBanners && health == SyncHealth.pending) {
      spec = _BannerSpec(
        color: Colors.blueGrey.shade600,
        icon: Icons.cloud_upload_outlined,
        text: 'Backing up your changes…',
      );
    }

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 300),
            crossFadeState:
                spec != null ? CrossFadeState.showFirst : CrossFadeState.showSecond,
            // The banner sits above the app's Navigator, so it has no Material
            // ancestor: without this the text gets Flutter's yellow double
            // underline. The light status-bar icons stay readable on the
            // coloured strip even in the light theme.
            firstChild: Material(
              type: MaterialType.transparency,
              child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle.light,
              child: InkWell(
              onTap: spec?.showFixAction == true
                  ? () {
                      try {
                        ref.read(appRouterProvider).push('/settings');
                      } catch (_) {}
                    }
                  : null,
              child: Container(
              width: double.infinity,
              color: spec?.color ?? Colors.transparent,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
              child: SafeArea(
                bottom: false,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(spec?.icon ?? Icons.cloud_off_rounded,
                        size: 14, color: Colors.white),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        spec?.text ?? '',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    if (spec?.showFixAction == true) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'Fix',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            ),
            ),
            ),
            secondChild: const SizedBox.shrink(),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Visual description of whichever status banner is currently warranted.
class _BannerSpec {
  final Color color;
  final IconData icon;
  final String text;
  final bool showFixAction;

  const _BannerSpec({
    required this.color,
    required this.icon,
    required this.text,
    this.showFixAction = false,
  });
}

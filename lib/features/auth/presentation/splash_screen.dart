import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../../../core/security/secure_store.dart';
import '../../auth/providers/auth_providers.dart';

/// S1 — Splash Screen (doc 09 S1).
/// Plays the CalBudget intro video seamlessly on top of the matching cream canvas
/// while bootstrapping session restore, with zero black flash or second splash.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const Color _videoCanvasColor = Color(0xFFF7F6F0);

  late final AnimationController _animController;
  late final Animation<double> _fadeAnim;
  VideoPlayerController? _videoController;
  bool _videoReady = false;
  bool _firstFrameVisible = false;
  bool _videoFailed = false;
  // Returning users skip the video: show only the plain launch colour until ready.
  bool _quick = false;
  static const _seenKey = 'splash_video_seen';
  bool _disposed = false;
  final Completer<void> _splashDone = Completer<void>();

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnim = CurvedAnimation(parent: _animController, curve: Curves.easeIn);
    _animController.forward();
    _initVideoAndBootstrap();
  }

  Future<void> _initVideoAndBootstrap() async {
    // Load/play splash video and restore auth session in parallel so login/entry is fast.
    await Future.wait([
      _initVideo(),
      _waitForAuthLoaded(),
    ]);
    if (mounted && !_disposed) {
      // Router redirect handles auth state -> login or dashboard
      context.go('/dashboard');
    }
  }

  void _completeSplash() {
    if (!_splashDone.isCompleted) {
      _splashDone.complete();
    }
  }

  /// The full intro video plays the first time the app opens. After that it
  /// would add ~3 seconds to every start, so the app goes in as soon as it is ready.
  Future<bool> _shouldPlayVideo() async {
    try {
      final seen = await SecureStore.read(_seenKey).timeout(const Duration(milliseconds: 400));
      return seen != '1';
    } catch (_) {
      return true; // unknown: play it
    }
  }

  Future<void> _initVideo() async {
    if (!await _shouldPlayVideo()) {
      if (!_disposed && mounted) setState(() => _quick = true);
      _completeSplash();
      return;
    }
    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.asset('assets/calbudget.mp4');
      // A 1080p asset can take well over a second to open on a cold start,
      // so give the player enough time before falling back to the logo.
      await controller.initialize().timeout(const Duration(milliseconds: 4000));
      if (_disposed || !mounted) {
        if (controller.value.isInitialized) {
          unawaited(controller.dispose().catchError((_) {}));
        }
        return;
      }
      // Remember it as soon as it starts, so a force-close never makes it repeat.
      unawaited(SecureStore.write(_seenKey, '1').catchError((_) {}));
      await controller.setVolume(0);
      await controller.setLooping(false);
      try {
        await controller.setPlaybackSpeed(1.35);
      } catch (_) {}
      controller.addListener(_onVideoTick);
      _videoController = controller;
      setState(() => _videoReady = true);
      await controller.play();

      // Give ExoPlayer ~60ms to composite frame 0 before revealing the texture,
      // preventing the brief black surface frame while hardware buffers warm up.
      unawaited(Future<void>.delayed(const Duration(milliseconds: 60)).then((_) {
        if (!_disposed && mounted && !_firstFrameVisible) {
          setState(() => _firstFrameVisible = true);
        }
      }));

      // Wait until the video finishes (1.35x speed) or cap at 2.6s so login stays snappy.
      final duration = controller.value.duration;
      final scaledMs = duration > Duration.zero
          ? (duration.inMilliseconds / 1.35).round() + 150
          : 2600;
      final waitLimit = Duration(milliseconds: scaledMs.clamp(1200, 3300));
      await Future.any([
        _splashDone.future,
        Future<void>.delayed(waitLimit),
      ]);
    } catch (e) {
      debugPrint('Splash video failed: $e');
      // Fallback cleanly on environments without a platform video decoder (e.g. unit tests).
      // Do NOT await dispose() if initialize() failed before creating the native player,
      // because video_player's _creatingCompleter never completes on creation error.
      if (controller != null && controller.value.isInitialized) {
        unawaited(controller.dispose().catchError((_) {}));
      }
      if (!_disposed && mounted) {
        setState(() => _videoFailed = true);
        await Future.any([
          _splashDone.future,
          Future<void>.delayed(const Duration(milliseconds: 800)),
        ]);
      }
    } finally {
      _completeSplash();
    }
  }

  void _onVideoTick() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    final value = controller.value;
    if (!_firstFrameVisible && value.position > Duration.zero && mounted && !_disposed) {
      setState(() => _firstFrameVisible = true);
    }
    if (value.isCompleted ||
        (value.duration > Duration.zero &&
            value.position >= value.duration - const Duration(milliseconds: 50))) {
      _completeSplash();
    }
  }

  Future<void> _waitForAuthLoaded() async {
    if (!mounted || _disposed) return;

    // Wait until auth state has finished loading (session restore completes)
    int waited = 0;
    while (mounted && !_disposed) {
      final authState = ref.read(authStateNotifierProvider);
      if (!authState.isLoading) break;
      if (waited >= 4500) break; // max 4.5s safety timeout
      await Future.delayed(const Duration(milliseconds: 50));
      waited += 50;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_splashDone.isCompleted) {
      _splashDone.complete();
    }
    _videoController?.removeListener(_onVideoTick);
    final controller = _videoController;
    _videoController = null;
    if (controller != null && controller.value.isInitialized) {
      unawaited(controller.dispose().catchError((_) {}));
    }
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final controller = _videoController;

    if (_quick) {
      return const Scaffold(backgroundColor: _videoCanvasColor, body: SizedBox.expand());
    }

    // Keep the exact cream canvas visible while the video prepares or warms frame 0
    // so the user never sees a dark fallback splash screen before the video starts.
    if (!_videoFailed) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _completeSplash,
          child: Scaffold(
            backgroundColor: _videoCanvasColor,
            body: (_videoReady && controller != null && controller.value.isInitialized)
              ? AnimatedOpacity(
                  opacity: _firstFrameVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 120),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final screenAspect = constraints.maxWidth /
                          (constraints.maxHeight > 0 ? constraints.maxHeight : 1);
                      final videoAspect = controller.value.aspectRatio > 0
                          ? controller.value.aspectRatio
                          : 9 / 16;
                      // Cover on phones so it fills edge-to-edge cleanly; contain on wide tablets
                      // so the CalBudget logo and title are never cropped.
                      final fit = screenAspect <= videoAspect * 1.35
                          ? BoxFit.cover
                          : BoxFit.contain;

                      return SizedBox.expand(
                        child: FittedBox(
                          fit: fit,
                          child: SizedBox(
                            width: controller.value.size.width > 0
                                ? controller.value.size.width
                                : 720,
                            height: controller.value.size.height > 0
                                ? controller.value.size.height
                                : 1280,
                            child: VideoPlayer(controller),
                          ),
                        ),
                      );
                    },
                  ),
                )
              : const SizedBox.expand(),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: cs.surface,
      body: FadeTransition(
        opacity: _fadeAnim,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 44,
                  color: cs.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                'CalBudget',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: cs.onSurface,
                    ),
              ),
              const SizedBox(height: 8),
              Text(
                'Your household finances, clarified.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 48),
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: cs.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

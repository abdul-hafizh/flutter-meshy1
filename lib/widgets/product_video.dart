import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../services/api_config.dart';
import '../theme/app_theme.dart';

/// A product's video as one page of its photo gallery. Nothing is downloaded
/// until the customer taps play (a file can be up to 300 MB): until then it
/// shows [poster] with a play button.
class ProductVideo extends StatefulWidget {
  final String path;

  /// Shown until the video plays — the product's main photo.
  final Widget poster;

  const ProductVideo({super.key, required this.path, required this.poster});

  @override
  State<ProductVideo> createState() => _ProductVideoState();
}

class _ProductVideoState extends State<ProductVideo> {
  VideoPlayerController? _controller;
  bool _loading = false;
  bool _failed = false;
  bool _fullscreen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Another page opened on top (cart, chat, …): stop the sound. Not for our own full-screen page.
    if (!TickerMode.valuesOf(context).enabled && !_fullscreen) {
      // After this frame: pausing notifies the controls, which can't rebuild mid-build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller?.pause();
      });
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_loading) return;
    final controller = VideoPlayerController.networkUrl(Uri.parse(ApiConfig.assetUrl(widget.path)));
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
      await controller.play();
    } catch (e) {
      debugPrint('Product video failed: $e');
      if (_controller != controller) unawaited(controller.dispose());
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openFullscreen(VideoPlayerController controller) async {
    _fullscreen = true;
    await Navigator.of(context).push(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _VideoFullscreen(controller: controller)),
    );
    _fullscreen = false;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller != null) {
      return ColoredBox(
        color: Colors.black,
        child: _VideoControls(controller: controller, onFullscreen: () => _openFullscreen(controller)),
      );
    }
    return Semantics(
      button: true,
      label: 'Putar video produk',
      child: GestureDetector(
        onTap: _start,
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.poster,
            const ColoredBox(color: Colors.black38),
            Center(
              child: _loading
                  ? const CircularProgressIndicator(color: Colors.white)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _PlayBadge(size: 64),
                        const SizedBox(height: 10),
                        Text(
                          _failed ? 'Video gagal dimuat. Ketuk untuk coba lagi.' : 'Putar video produk',
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small play mark over the video's thumbnail / picture.
class _PlayBadge extends StatelessWidget {
  final double size;

  const _PlayBadge({required this.size});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
        child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: size * 0.62),
      );
}

/// The video's entry in the gallery's thumbnail strip.
class ProductVideoThumb extends StatelessWidget {
  final Widget poster;

  const ProductVideoThumb({super.key, required this.poster});

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          poster,
          const ColoredBox(color: Colors.black26),
          const Center(child: _PlayBadge(size: 26)),
        ],
      );
}

/// The playing video: tap = pause/play, a bar to seek, and (inline) a full-screen button.
class _VideoControls extends StatelessWidget {
  final VideoPlayerController controller;
  final VoidCallback? onFullscreen;

  const _VideoControls({required this.controller, this.onFullscreen});

  static String _time(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) => Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => value.isPlaying ? controller.pause() : controller.play(),
            child: Center(
              child: AspectRatio(aspectRatio: value.aspectRatio, child: VideoPlayer(controller)),
            ),
          ),
          if (value.isBuffering && value.isPlaying)
            const IgnorePointer(child: Center(child: CircularProgressIndicator(color: Colors.white)))
          else if (!value.isPlaying)
            const IgnorePointer(child: Center(child: _PlayBadge(size: 64))),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.only(left: 14, right: 4),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black87],
                ),
              ),
              child: Row(
                children: [
                  Text(
                    '${_time(value.position)} / ${_time(value.duration)}',
                    style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: VideoProgressIndicator(
                      controller,
                      allowScrubbing: true,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      colors: const VideoProgressColors(
                        playedColor: AppColors.purple,
                        bufferedColor: Colors.white38,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: value.volume == 0 ? 'Nyalakan suara' : 'Matikan suara',
                    icon: Icon(value.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white, size: 20),
                    onPressed: () => controller.setVolume(value.volume == 0 ? 1 : 0),
                  ),
                  if (onFullscreen != null)
                    IconButton(
                      tooltip: 'Layar penuh',
                      icon: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 24),
                      onPressed: onFullscreen,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoFullscreen extends StatelessWidget {
  final VideoPlayerController controller;

  const _VideoFullscreen({required this.controller});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: SafeArea(top: false, child: _VideoControls(controller: controller)),
      );
}

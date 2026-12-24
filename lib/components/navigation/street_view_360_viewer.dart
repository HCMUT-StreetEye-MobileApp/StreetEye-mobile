import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import '../../models/p1_landmark_models.dart';
import '../../theme/streeteye_tokens.dart';

/// Zero-dependency interactive **360° equirectangular Street View viewer**.
///
/// - For `image.isPanorama360 == true`: renders a seamless 360° window via
///   `CustomPainter` (`drawImageRect` wraps across the `0° / 360°` seam with no
///   gap). Drag left/right to rotate full 360°, drag up/down to tilt, double-tap
///   or press `"Đặt lại"` to re-align with the rider's approach heading, and tap
///   expand for a full-screen immersive modal.
/// - For standard forward-facing road dashcam photos: renders inside an
///   `InteractiveViewer` for smooth pan & zoom.
class StreetView360Viewer extends StatefulWidget {
  const StreetView360Viewer({
    super.key,
    required this.image,
    this.targetHeadingDeg,
    this.height = 172,
    this.interactive = true,
    this.useFullRes = false,
    this.onExpandFullScreen,
    this.fallbackWidget,
    this.showControls = false,
  });

  final LandmarkImageInfo image;
  final double? targetHeadingDeg;
  final double height;
  final bool interactive;
  final bool useFullRes;
  final VoidCallback? onExpandFullScreen;
  final Widget? fallbackWidget;

  /// Shows explicit zoom `+`/`-` buttons (enabled in full-screen modal).
  final bool showControls;

  static String compassLabelVi(double deg) {
    final normalized = ((deg % 360) + 360) % 360;
    const dirs = ['B', 'ĐB', 'Đ', 'ĐN', 'N', 'TN', 'T', 'TB'];
    final idx = ((normalized + 22.5) / 45).floor() % 8;
    return '${dirs[idx]} ${normalized.round()}°';
  }

  @override
  State<StreetView360Viewer> createState() => _StreetView360ViewerState();
}

class _StreetView360ViewerState extends State<StreetView360Viewer> {
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  ui.Image? _decodedImage;
  bool _loading = true;
  bool _failed = false;
  bool _triedFallbackUrl = false;
  bool _hasDragged = false;

  late double _initialYawDeg;
  late double _yawDeg;
  double _pitchOffset = 0.0; // [-0.32, +0.32]
  double _zoom = 1.0; // [1.0, 2.5]

  @override
  void initState() {
    super.initState();
    _resetOrientation();
    _loadImage();
  }

  @override
  void didUpdateWidget(covariant StreetView360Viewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.url != widget.image.url ||
        oldWidget.image.fullResUrl != widget.image.fullResUrl ||
        oldWidget.useFullRes != widget.useFullRes) {
      _triedFallbackUrl = false;
      _hasDragged = false;
      _resetOrientation();
      _loadImage();
    } else if (oldWidget.targetHeadingDeg != widget.targetHeadingDeg ||
        oldWidget.image.compassAngle != widget.image.compassAngle) {
      _resetOrientation();
    }
  }

  void _resetOrientation() {
    final img = widget.image;
    if (img.isPanorama360 &&
        img.compassAngle != null &&
        widget.targetHeadingDeg != null) {
      _initialYawDeg =
          ((widget.targetHeadingDeg! - img.compassAngle!) % 360 + 360) % 360;
    } else {
      _initialYawDeg = 0;
    }
    _yawDeg = _initialYawDeg;
    _pitchOffset = 0;
    _zoom = 1.0;
  }

  double get _currentCompassDeg {
    final base = widget.image.compassAngle ?? 0;
    return ((base + _yawDeg) % 360 + 360) % 360;
  }

  double get _yawDeltaFromInitial {
    final diff = ((_yawDeg - _initialYawDeg + 540) % 360) - 180;
    return diff.abs();
  }

  void _detachStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  ImageProvider _providerForUrl(String url) {
    if (url.trim().startsWith('asset://')) {
      return AssetImage(url.trim().substring('asset://'.length));
    }
    return NetworkImage(url);
  }

  void _loadImage({String? overrideUrl}) {
    _detachStream();
    final targetUrl = overrideUrl ??
        ((widget.useFullRes &&
                widget.image.fullResUrl != null &&
                widget.image.fullResUrl!.isNotEmpty)
            ? widget.image.fullResUrl!
            : widget.image.url);

    setState(() {
      _loading = true;
      _failed = false;
    });

    final provider = _providerForUrl(targetUrl);
    final stream = provider.resolve(const ImageConfiguration());
    final listener = ImageStreamListener(
      (ImageInfo info, bool _) {
        if (!mounted) return;
        setState(() {
          _decodedImage = info.image;
          _loading = false;
          _failed = false;
        });
      },
      onError: (_, _) {
        if (!mounted) return;
        if (!_triedFallbackUrl &&
            widget.useFullRes &&
            targetUrl != widget.image.url) {
          _triedFallbackUrl = true;
          _loadImage(overrideUrl: widget.image.url);
          return;
        }
        setState(() {
          _loading = false;
          _failed = true;
        });
      },
    );
    _imageStream = stream;
    _streamListener = listener;
    stream.addListener(listener);
  }

  void _onPanUpdate(DragUpdateDetails details, double viewWidth) {
    if (!widget.interactive || !widget.image.isPanorama360) return;
    final fovDeg = 95.0 / _zoom;
    final degPerPx = fovDeg / viewWidth.clamp(120, 4000);
    setState(() {
      _hasDragged = true;
      _yawDeg =
          ((_yawDeg - details.delta.dx * degPerPx) % 360 + 360) % 360;
      _pitchOffset = (_pitchOffset - details.delta.dy * 0.002).clamp(-0.32, 0.32);
    });
  }

  void _adjustZoom(double delta) {
    setState(() {
      _zoom = (_zoom + delta).clamp(1.0, 2.5);
    });
  }

  @override
  void dispose() {
    _detachStream();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return widget.fallbackWidget ??
          Container(
            height: widget.height,
            color: StreetEyeColors.navDarkCard,
            alignment: Alignment.center,
            child: const Text(
              'Không tải được ảnh đường phố',
              style: TextStyle(color: StreetEyeColors.inkOnDarkMuted, fontSize: 12),
            ),
          );
    }

    final is360 = widget.image.isPanorama360;

    return ClipRRect(
      borderRadius: widget.showControls
          ? BorderRadius.zero
          : StreetEyeRadii.control,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewWidth = constraints.maxWidth;
            return Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: StreetEyeColors.navDarkCard),
                if (_decodedImage != null)
                  if (is360)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: widget.interactive
                          ? (d) => _onPanUpdate(d, viewWidth)
                          : null,
                      onDoubleTap: widget.interactive
                          ? () => setState(_resetOrientation)
                          : null,
                      child: CustomPaint(
                        painter: _PanoramaPainter(
                          image: _decodedImage!,
                          yawDeg: _yawDeg,
                          pitchOffset: _pitchOffset,
                          zoom: _zoom,
                        ),
                      ),
                    )
                  else
                    InteractiveViewer(
                      panEnabled: widget.interactive,
                      scaleEnabled: widget.interactive,
                      minScale: 1.0,
                      maxScale: 3.0,
                      child: RawImage(
                        image: _decodedImage,
                        fit: BoxFit.cover,
                      ),
                    ),

                if (_loading)
                  Container(
                    color: StreetEyeColors.navDarkCard.withValues(alpha: 0.72),
                    alignment: Alignment.center,
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: StreetEyeColors.inkOnDark,
                          ),
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Đang tải ảnh đường phố...',
                          style: TextStyle(
                            color: StreetEyeColors.inkOnDark,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),

                // Top-left: 360° + Compass badge (or "Ảnh mặt đường")
                Positioned(
                  top: 8,
                  left: 8,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: is360
                              ? StreetEyeColors.primaryBlue
                              : StreetEyeColors.navDarkOverlay,
                          borderRadius: StreetEyeRadii.pillRadius,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              is360
                                  ? Icons.threesixty_rounded
                                  : Icons.directions_car_filled_outlined,
                              size: 14,
                              color: StreetEyeColors.inkOnDark,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              is360 ? '360°' : 'Ảnh mặt đường',
                              style: const TextStyle(
                                color: StreetEyeColors.inkOnDark,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (is360) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: StreetEyeColors.navDarkOverlay,
                            borderRadius: StreetEyeRadii.pillRadius,
                          ),
                          child: Text(
                            StreetView360Viewer.compassLabelVi(
                              _currentCompassDeg,
                            ),
                            style: const TextStyle(
                              color: StreetEyeColors.inkOnDark,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Top-right: Attribution + optional Fullscreen expand button
                Positioned(
                  top: 8,
                  right: 8,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: StreetEyeColors.navDarkOverlay,
                          borderRadius: StreetEyeRadii.pillRadius,
                        ),
                        child: Text(
                          widget.image.attribution,
                          style: const TextStyle(
                            color: StreetEyeColors.inkOnDark,
                            fontSize: 10.5,
                          ),
                        ),
                      ),
                      if (widget.onExpandFullScreen != null) ...[
                        const SizedBox(width: 6),
                        Semantics(
                          button: true,
                          label: is360
                              ? 'Mở xem 360° toàn màn hình'
                              : 'Phóng to ảnh toàn màn hình',
                          child: Material(
                            color: StreetEyeColors.navDarkOverlay,
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: widget.onExpandFullScreen,
                              child: const SizedBox(
                                width: 32,
                                height: 32,
                                child: Icon(
                                  Icons.fullscreen_rounded,
                                  color: StreetEyeColors.inkOnDark,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // Bottom-right: Drag hint / Reset button
                if (widget.interactive && is360 && !_loading)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: _yawDeltaFromInitial > 3 || _zoom > 1.01
                        ? Material(
                            color: StreetEyeColors.navDarkOverlay,
                            borderRadius: StreetEyeRadii.pillRadius,
                            child: InkWell(
                              borderRadius: StreetEyeRadii.pillRadius,
                              onTap: () => setState(_resetOrientation),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.explore_rounded,
                                      size: 14,
                                      color: StreetEyeColors.inkOnDark,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Đặt lại hướng đi',
                                      style: TextStyle(
                                        color: StreetEyeColors.inkOnDark,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : !_hasDragged
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: StreetEyeColors.navDarkOverlay,
                                  borderRadius: StreetEyeRadii.pillRadius,
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.swipe_rounded,
                                      size: 14,
                                      color: StreetEyeColors.inkOnDark,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Kéo để xoay 360°',
                                      style: TextStyle(
                                        color: StreetEyeColors.inkOnDark,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                  ),

                // Optional zoom +/- controls in full-screen modal
                if (widget.showControls && is360)
                  Positioned(
                    left: 16,
                    bottom: 24,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ZoomCircleButton(
                          icon: Icons.add_rounded,
                          tooltip: 'Phóng to',
                          onTap: () => _adjustZoom(0.35),
                        ),
                        const SizedBox(height: 8),
                        _ZoomCircleButton(
                          icon: Icons.remove_rounded,
                          tooltip: 'Thu nhỏ',
                          onTap: () => _adjustZoom(-0.35),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ZoomCircleButton extends StatelessWidget {
  const _ZoomCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: StreetEyeColors.navDarkOverlay,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: StreetEyeSpacing.minTouchTarget,
            height: StreetEyeSpacing.minTouchTarget,
            child: Icon(icon, color: StreetEyeColors.inkOnDark, size: 22),
          ),
        ),
      ),
    );
  }
}

/// Renders a horizontal FOV window out of an equirectangular 360° panorama,
/// splitting cleanly across the `0° / 360°` seam so rotation is infinite.
class _PanoramaPainter extends CustomPainter {
  const _PanoramaPainter({
    required this.image,
    required this.yawDeg,
    required this.pitchOffset,
    required this.zoom,
  });

  final ui.Image image;
  final double yawDeg;
  final double pitchOffset;
  final double zoom;

  @override
  void paint(Canvas canvas, Size size) {
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    if (imgW <= 0 || imgH <= 0 || size.width <= 0 || size.height <= 0) return;

    final hFovFraction = (95.0 / 360.0) / zoom;
    final srcWidth = (imgW * hFovFraction).clamp(1.0, imgW);

    // Match destination aspect ratio so the road never looks stretched
    final desiredSrcHeight = srcWidth * (size.height / size.width);
    final srcHeight = desiredSrcHeight.clamp(1.0, imgH);
    final maxTop = (imgH - srcHeight).clamp(0.0, imgH);
    final centerTop = maxTop * (0.5 + pitchOffset);
    final srcTop = centerTop.clamp(0.0, maxTop);

    // Equirectangular KartaView/360° panoramas place forward heading at the
    // horizontal center (`imgW / 2`), so yawDeg = 0 maps to +180°.
    final centerX = ((((yawDeg + 180.0) % 360) + 360) % 360) / 360.0 * imgW;
    var leftX = centerX - srcWidth / 2;
    while (leftX < 0) {
      leftX += imgW;
    }
    while (leftX >= imgW) {
      leftX -= imgW;
    }

    final paint = Paint()..filterQuality = FilterQuality.medium;

    if (leftX + srcWidth <= imgW) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(leftX, srcTop, srcWidth, srcHeight),
        Offset.zero & size,
        paint,
      );
    } else {
      // Seamless wrap across 360° -> 0° boundary
      final firstW = imgW - leftX;
      final secondW = srcWidth - firstW;
      final destSplitX = (firstW / srcWidth) * size.width;

      canvas.drawImageRect(
        image,
        Rect.fromLTWH(leftX, srcTop, firstW, srcHeight),
        Rect.fromLTWH(0, 0, destSplitX, size.height),
        paint,
      );
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, srcTop, secondW, srcHeight),
        Rect.fromLTWH(destSplitX, 0, size.width - destSplitX, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PanoramaPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.yawDeg != yawDeg ||
      oldDelegate.pitchOffset != pitchOffset ||
      oldDelegate.zoom != zoom;
}

/// Full-screen interactive Street View modal supporting continuous 360° rotation,
/// zoom controls, heading reset, and close button.
class StreetView360Modal extends StatelessWidget {
  const StreetView360Modal({
    super.key,
    required this.image,
    required this.title,
    this.subtitle,
    this.targetHeadingDeg,
  });

  final LandmarkImageInfo image;
  final String title;
  final String? subtitle;
  final double? targetHeadingDeg;

  static Future<void> show(
    BuildContext context, {
    required LandmarkImageInfo image,
    required String title,
    String? subtitle,
    double? targetHeadingDeg,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      useSafeArea: false,
      builder: (_) => StreetView360Modal(
        image: image,
        title: title,
        subtitle: subtitle,
        targetHeadingDeg: targetHeadingDeg,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          Container(
            color: StreetEyeColors.navDarkSurface,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: StreetEyeSpacing.md,
                  vertical: StreetEyeSpacing.sm,
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      constraints: const BoxConstraints(
                        minWidth: StreetEyeSpacing.minTouchTarget,
                        minHeight: StreetEyeSpacing.minTouchTarget,
                      ),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: StreetEyeColors.inkOnDark,
                      ),
                      tooltip: 'Đóng Street View',
                    ),
                    const SizedBox(width: StreetEyeSpacing.xs),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: StreetEyeTypography.titleMedium.copyWith(
                              color: StreetEyeColors.inkOnDark,
                            ),
                          ),
                          if (subtitle != null && subtitle!.isNotEmpty)
                            Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: StreetEyeTypography.caption.copyWith(
                                color: StreetEyeColors.inkOnDarkMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: StreetView360Viewer(
              image: image,
              targetHeadingDeg: targetHeadingDeg,
              height: screenHeight,
              interactive: true,
              useFullRes: true,
              showControls: true,
            ),
          ),
        ],
      ),
    );
  }
}

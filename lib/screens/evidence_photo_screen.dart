import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/contributions/contribution.dart';
import '../services/photos/photo_upload_service.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_banner.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_pill.dart';
import '../ui/widgets/app_top_bar.dart';

/// Abstraction over camera permission checks for widget tests.
abstract interface class CameraPermissionGateway {
  Future<PermissionStatus> checkCamera();
  Future<PermissionStatus> requestCamera();
  Future<bool> openSettings();
}

class SystemCameraPermissionGateway implements CameraPermissionGateway {
  const SystemCameraPermissionGateway();

  @override
  Future<PermissionStatus> checkCamera() => Permission.camera.status;

  @override
  Future<PermissionStatus> requestCamera() => Permission.camera.request();

  @override
  Future<bool> openSettings() => openAppSettings();
}

/// Abstraction over `image_picker` so tests can simulate camera/gallery picks.
abstract interface class PhotoPickerGateway {
  Future<String?> pickFromCamera();
  Future<String?> pickFromGallery();
}

class SystemPhotoPickerGateway implements PhotoPickerGateway {
  SystemPhotoPickerGateway({ImagePicker? picker}) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<String?> pickFromCamera() async {
    final file = await _picker.pickImage(
      source: ImageSource.camera,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 78,
    );
    return file?.path;
  }

  @override
  Future<String?> pickFromGallery() async {
    final file = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 78,
    );
    return file?.path;
  }
}

/// Screen to attach optional evidence photos to a submitted report, including
/// upload states and the camera-permission-denied fallback.
class EvidencePhotoScreen extends StatefulWidget {
  const EvidencePhotoScreen({
    super.key,
    required this.reportEventId,
    required this.reportId,
    required this.hazardType,
    required this.submittedAt,
    required this.photoService,
    this.permissionGateway = const SystemCameraPermissionGateway(),
    this.pickerGateway,
    this.initialCameraDenied = false,
  });

  static Future<void> push(
    BuildContext context, {
    required String reportEventId,
    required String? reportId,
    required HazardType hazardType,
    required DateTime submittedAt,
    required PhotoUploadService photoService,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => EvidencePhotoScreen(
          reportEventId: reportEventId,
          reportId: reportId,
          hazardType: hazardType,
          submittedAt: submittedAt,
          photoService: photoService,
        ),
      ),
    );
  }

  final String reportEventId;
  final String? reportId;
  final HazardType hazardType;
  final DateTime submittedAt;
  final PhotoUploadService photoService;
  final CameraPermissionGateway permissionGateway;
  final PhotoPickerGateway? pickerGateway;
  final bool initialCameraDenied;

  @override
  State<EvidencePhotoScreen> createState() => _EvidencePhotoScreenState();
}

class _EvidencePhotoScreenState extends State<EvidencePhotoScreen> {
  late final PhotoPickerGateway _picker;
  late bool _cameraDenied;
  String? _errorMessage;
  bool _picking = false;

  @override
  void initState() {
    super.initState();
    _picker = widget.pickerGateway ?? SystemPhotoPickerGateway();
    _cameraDenied = widget.initialCameraDenied;
  }

  Future<void> _onAddTileTap() async {
    if (_picking) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.s16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppButton(
                label: 'Chụp ảnh',
                icon: AppIcons.camera,
                onPressed: () => Navigator.of(sheetCtx).pop('camera'),
              ),
              const SizedBox(height: AppSpace.s12),
              AppButton(
                label: 'Chọn ảnh từ thư viện',
                icon: AppIcons.image,
                variant: AppButtonVariant.secondary,
                onPressed: () => Navigator.of(sheetCtx).pop('gallery'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'camera') {
      await _takePhoto();
    } else {
      await _pickFromGallery();
    }
  }

  Future<void> _takePhoto() async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _errorMessage = null;
    });
    try {
      var status = await widget.permissionGateway.checkCamera();
      if (!status.isGranted) {
        status = await widget.permissionGateway.requestCamera();
      }
      if (!mounted) return;
      if (!status.isGranted) {
        setState(() => _cameraDenied = true);
        return;
      }
      setState(() => _cameraDenied = false);
      final path = await _picker.pickFromCamera();
      if (!mounted || path == null) return;
      await _enqueue(path);
    } on Object {
      if (mounted) {
        setState(() => _errorMessage = 'Không mở được camera trên thiết bị này.');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickFromGallery() async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _errorMessage = null;
    });
    try {
      final path = await _picker.pickFromGallery();
      if (!mounted || path == null) return;
      setState(() => _cameraDenied = false);
      await _enqueue(path);
    } on Object {
      if (mounted) {
        setState(() => _errorMessage = 'Không mở được thư viện ảnh.');
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _enqueue(String path) async {
    final result = await widget.photoService.addPhotoFile(
      reportEventId: widget.reportEventId,
      reportId: widget.reportId,
      sourcePath: path,
    );
    if (!mounted) return;
    if (!result.isSuccess) {
      setState(() {
        _errorMessage = switch (result.failure!) {
          PhotoAddFailure.limitReached => 'Đã đạt tối đa 5 ảnh cho báo cáo này.',
          PhotoAddFailure.fileTooLarge => 'Ảnh vượt quá 2 MB. Vui lòng chọn ảnh nhẹ hơn.',
          PhotoAddFailure.unsupportedType => 'Chỉ hỗ trợ ảnh JPEG, PNG hoặc WebP.',
          PhotoAddFailure.missingFile => 'Không đọc được tệp ảnh đã chọn.',
        };
      });
    }
  }

  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: AppTopBar(
        title: 'Thêm ảnh chứng cứ',
        onBack: _close,
      ),
      body: ListenableBuilder(
        listenable: widget.photoService,
        builder: (context, _) {
          final photos = widget.photoService.photosForReport(widget.reportEventId);
          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(AppSpace.s16),
                  children: [
                    _ReportSummaryCard(
                      hazardType: widget.hazardType,
                      reportId: widget.reportId,
                      submittedAt: widget.submittedAt,
                    ),
                    const SizedBox(height: AppSpace.s16),
                    if (_cameraDenied)
                      _CameraDeniedCard(
                        onOpenSettings: () => widget.permissionGateway.openSettings(),
                        onPickFromGallery: _pickFromGallery,
                      )
                    else ...[
                      const AppBanner(
                        type: AppBannerType.info,
                        message:
                            'Báo cáo đã lưu. Ảnh chỉ hiện công khai sau khi được duyệt, lỗi tải ảnh không ảnh hưởng báo cáo.',
                      ),
                      if (_errorMessage != null) ...[
                        const SizedBox(height: AppSpace.s12),
                        AppBanner(type: AppBannerType.error, message: _errorMessage!),
                      ],
                      const SizedBox(height: AppSpace.s16),
                      Text(
                        'Ảnh (${photos.length}/${PhotoUploadService.maxPhotosPerReport})',
                        style: AppText.titleM.copyWith(color: AppColors.textPrimary),
                      ),
                      const SizedBox(height: AppSpace.s12),
                      _PhotoGrid(
                        photos: photos,
                        onRetry: widget.photoService.retryPhoto,
                        onAddTap: photos.length < PhotoUploadService.maxPhotosPerReport
                            ? _onAddTileTap
                            : null,
                      ),
                      const SizedBox(height: AppSpace.s16),
                      Row(
                        children: [
                          const AppIcon(AppIcons.alert, size: 16, color: AppColors.statusPending),
                          const SizedBox(width: AppSpace.s8),
                          Expanded(
                            child: Text(
                              'Chỉ chụp khi đã dừng xe an toàn.',
                              style: AppText.caption.copyWith(color: AppColors.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              _buildBottomBar(),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBottomBar() {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpace.s16,
        AppSpace.s12,
        AppSpace.s16,
        bottomPad > 0 ? bottomPad + AppSpace.s8 : AppSpace.s16,
      ),
      decoration: const BoxDecoration(
        color: AppColors.bgSurface,
        border: Border(top: BorderSide(color: AppColors.borderDefault)),
      ),
      child: _cameraDenied
          ? SizedBox(
              width: double.infinity,
              child: AppButton(
                label: 'Bỏ qua, không thêm ảnh',
                variant: AppButtonVariant.secondary,
                onPressed: _close,
              ),
            )
          : Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Để sau',
                    variant: AppButtonVariant.secondary,
                    onPressed: _close,
                  ),
                ),
                const SizedBox(width: AppSpace.s12),
                Expanded(
                  child: AppButton(
                    label: 'Xong',
                    icon: AppIcons.check,
                    onPressed: _close,
                  ),
                ),
              ],
            ),
    );
  }
}

class _ReportSummaryCard extends StatelessWidget {
  const _ReportSummaryCard({
    required this.hazardType,
    required this.reportId,
    required this.submittedAt,
  });

  final HazardType hazardType;
  final String? reportId;
  final DateTime submittedAt;

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (hazardType) {
      HazardType.pothole => ('Ổ gà', AppIcons.pothole, AppColors.hazardPothole),
      HazardType.flood => ('Ngập nước', AppIcons.flood, AppColors.hazardFlood),
      HazardType.roadwork => ('Công trình', AppIcons.construction, AppColors.hazardConstruction),
      HazardType.unknown => ('Chưa rõ loại', AppIcons.unknown, AppColors.hazardUnknown),
    };
    final shortId = reportId != null
        ? (reportId!.length > 8 ? reportId!.substring(0, 8) : reportId!)
        : 'Chờ biên nhận';
    final time = submittedAt.toLocal().toIso8601String().substring(11, 16);

    return Container(
      padding: const EdgeInsets.all(AppSpace.s12),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: AppIcon(icon, size: 22, color: AppColors.textOnColor),
          ),
          const SizedBox(width: AppSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  reportId != null ? 'Mã $shortId · gửi lúc $time' : 'Chờ gửi · lúc $time',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption.copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.s8),
          AppPill(
            label: reportId != null ? 'Đã gửi' : 'Chờ gửi',
            icon: reportId != null ? AppIcons.check : AppIcons.clock,
            color: reportId != null ? AppColors.statusResolved : AppColors.statusPending,
            background:
                reportId != null ? AppColors.statusResolvedSoft : AppColors.statusPendingSoft,
          ),
        ],
      ),
    );
  }
}

class _CameraDeniedCard extends StatelessWidget {
  const _CameraDeniedCard({
    required this.onOpenSettings,
    required this.onPickFromGallery,
  });

  final VoidCallback onOpenSettings;
  final VoidCallback onPickFromGallery;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.s24),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.bgCanvas,
              shape: BoxShape.circle,
            ),
            child: const AppIcon(AppIcons.camera, size: 28, color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpace.s16),
          Text(
            'Chưa có quyền dùng camera',
            textAlign: TextAlign.center,
            style: AppText.titleM.copyWith(color: AppColors.textPrimary),
          ),
          const SizedBox(height: AppSpace.s8),
          Text(
            'Bật quyền Camera trong Cài đặt để chụp ảnh chứng cứ. Báo cáo của bạn đã được gửi – ảnh chỉ là tuỳ chọn.',
            textAlign: TextAlign.center,
            style: AppText.bodySmall.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpace.s20),
          SizedBox(
            width: double.infinity,
            child: AppButton(label: 'Mở Cài đặt', onPressed: onOpenSettings),
          ),
          const SizedBox(height: AppSpace.s12),
          SizedBox(
            width: double.infinity,
            child: AppButton(
              label: 'Chọn ảnh từ thư viện',
              icon: AppIcons.image,
              variant: AppButtonVariant.secondary,
              onPressed: onPickFromGallery,
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoGrid extends StatelessWidget {
  const _PhotoGrid({
    required this.photos,
    required this.onRetry,
    this.onAddTap,
  });

  final List<EvidencePhotoRecord> photos;
  final ValueChanged<String> onRetry;
  final VoidCallback? onAddTap;

  @override
  Widget build(BuildContext context) {
    final totalSlots = photos.length + (onAddTap != null ? 1 : 0);
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 10.0;
        final tileWidth = (constraints.maxWidth - spacing * 2) / 3;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var i = 0; i < totalSlots; i++)
              SizedBox(
                width: tileWidth,
                height: tileWidth * 1.1,
                child: i < photos.length
                    ? _PhotoTile(
                        photo: photos[i],
                        onRetry: () => onRetry(photos[i].id),
                      )
                    : _AddPhotoTile(onTap: onAddTap!),
              ),
          ],
        );
      },
    );
  }
}

class _PhotoTile extends StatelessWidget {
  const _PhotoTile({required this.photo, required this.onRetry});

  final EvidencePhotoRecord photo;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final failed = photo.status == EvidencePhotoStatus.failed;
    final tile = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: failed ? Border.all(color: AppColors.statusActive, width: 2) : null,
        color: AppColors.bgSurface,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            File(photo.localPath),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const ColoredBox(
              color: AppColors.bgCanvas,
              child: Center(
                child: AppIcon(AppIcons.image, size: 28, color: AppColors.textMuted),
              ),
            ),
          ),
          if (photo.status == EvidencePhotoStatus.pendingReview)
            Positioned(
              left: 6,
              right: 6,
              bottom: 6,
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: const AppPill(
                    label: 'Chờ duyệt',
                    icon: AppIcons.clock,
                    color: AppColors.statusPending,
                    background: AppColors.statusPendingSoft,
                  ),
                ),
              ),
            ),
          if (photo.status == EvidencePhotoStatus.queued)
            ColoredBox(
              color: AppColors.bgScrim.withValues(alpha: 0.48),
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AppIcon(AppIcons.clock, size: 22, color: AppColors.textOnColor),
                  SizedBox(height: 6),
                  Text(
                    'Chờ gửi',
                    style: TextStyle(
                      color: AppColors.textOnColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          if (photo.status == EvidencePhotoStatus.uploading)
            ColoredBox(
              color: AppColors.bgScrim.withValues(alpha: 0.56),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppSpinner(size: 20, color: AppColors.textOnColor),
                    SizedBox(height: 8),
                    Text(
                      'Đang tải...',
                      style: TextStyle(
                        color: AppColors.textOnColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 6),
                    LinearProgressIndicator(
                      minHeight: 3,
                      color: AppColors.textOnColor,
                      backgroundColor: Colors.white24,
                    ),
                  ],
                ),
              ),
            ),
          if (failed)
            ColoredBox(
              color: AppColors.bgScrim.withValues(alpha: 0.56),
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AppIcon(AppIcons.refresh, size: 22, color: AppColors.textOnColor),
                  SizedBox(height: 6),
                  Text(
                    'Lỗi · Thử lại',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.textOnColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    if (!failed) return tile;
    return Semantics(
      button: true,
      label: 'Thử tải lại ảnh',
      child: GestureDetector(onTap: onRetry, child: tile),
    );
  }
}

class _AddPhotoTile extends StatelessWidget {
  const _AddPhotoTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Chụp thêm ảnh',
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: CustomPaint(
          painter: _DashedBorderPainter(),
          child: const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(AppIcons.camera, size: 26, color: AppColors.textSecondary),
                SizedBox(height: 6),
                Text(
                  'Chụp thêm',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect.deflate(1), const Radius.circular(AppRadius.md));
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = AppColors.borderDefault
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    const dash = 6.0;
    const gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

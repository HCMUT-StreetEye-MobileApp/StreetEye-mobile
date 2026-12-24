import 'package:material_ui/material_ui.dart';
import '../../models/p1_hazard_models.dart';
import '../../theme/streeteye_tokens.dart';

/// Compact pre-ride detail sheet for a single hazard pin or a cluster of hazards.
class HazardDetailSheet extends StatelessWidget {
  const HazardDetailSheet({
    super.key,
    required this.cluster,
    this.onZoomToCluster,
    this.onHazardTap,
  });

  final HazardCluster cluster;
  final VoidCallback? onZoomToCluster;
  final ValueChanged<EnrichedHazard>? onHazardTap;

  static Future<void> show(
    BuildContext context, {
    required HazardCluster cluster,
    VoidCallback? onZoomToCluster,
    ValueChanged<EnrichedHazard>? onHazardTap,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: StreetEyeColors.surfaceWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: StreetEyeRadii.bottomSheet,
      ),
      builder: (_) => HazardDetailSheet(
        cluster: cluster,
        onZoomToCluster: onZoomToCluster,
        onHazardTap: onHazardTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          StreetEyeSpacing.xl,
          StreetEyeSpacing.md,
          StreetEyeSpacing.xl,
          StreetEyeSpacing.xl,
        ),
        child: cluster.isCluster
            ? _ClusterContent(
                cluster: cluster,
                onZoomToCluster: onZoomToCluster,
                onHazardTap: onHazardTap,
              )
            : _SingleHazardContent(hazard: cluster.primaryHazard),
      ),
    );
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        margin: const EdgeInsets.only(bottom: StreetEyeSpacing.md),
        decoration: const BoxDecoration(
          color: StreetEyeColors.borderLight,
          borderRadius: StreetEyeRadii.pillRadius,
        ),
      ),
    );
  }
}

class _SingleHazardContent extends StatelessWidget {
  const _SingleHazardContent({required this.hazard});

  final EnrichedHazard hazard;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final validPhoto = hazard.photos.where((p) => !p.isExpired(now)).firstOrNull;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SheetHandle(),
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: hazard.category.softColor,
                borderRadius: StreetEyeRadii.control,
              ),
              child: Icon(
                hazard.category.icon,
                color: hazard.category.color,
                size: 24,
              ),
            ),
            const SizedBox(width: StreetEyeSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hazard.category.labelVi,
                    style: StreetEyeTypography.titleLarge,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hazard.roadRef ??
                        '${hazard.location.latitude.toStringAsFixed(4)}, ${hazard.location.longitude.toStringAsFixed(4)}',
                    style: StreetEyeTypography.bodyMedium,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: StreetEyeSpacing.md),
        Wrap(
          spacing: StreetEyeSpacing.sm,
          runSpacing: StreetEyeSpacing.sm,
          children: [
            _StatusChip(
              label: hazard.verificationStatusLabelVi,
              bgColor: hazard.isUnverified
                  ? StreetEyeColors.warningBg
                  : StreetEyeColors.etaGreenSoft,
              inkColor: hazard.isUnverified
                  ? StreetEyeColors.warningInk
                  : StreetEyeColors.etaGreen,
            ),
            _StatusChip(
              label: hazard.severityLabelVi,
              bgColor: StreetEyeColors.surfaceSubtle,
              inkColor: StreetEyeColors.inkSecondary,
            ),
            if (hazard.confidenceScore != null)
              _StatusChip(
                label: 'Tin cậy ${hazard.confidenceScore!.round()}/100',
                bgColor: StreetEyeColors.primaryBlueSoft,
                inkColor: StreetEyeColors.primaryBlue,
              ),
          ],
        ),
        if (validPhoto != null) ...[
          const SizedBox(height: StreetEyeSpacing.md),
          ClipRRect(
            borderRadius: StreetEyeRadii.control,
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (validPhoto.isBundledAsset)
                    Image.asset(
                      validPhoto.assetPath,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: StreetEyeColors.surfaceSubtle,
                        alignment: Alignment.center,
                        child: const Text(
                          'Ảnh minh chứng tạm không khả dụng',
                          style: StreetEyeTypography.caption,
                        ),
                      ),
                    )
                  else
                    Image.network(
                      validPhoto.url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: StreetEyeColors.surfaceSubtle,
                        alignment: Alignment.center,
                        child: const Text(
                          'Ảnh minh chứng tạm không khả dụng',
                          style: StreetEyeTypography.caption,
                        ),
                      ),
                    ),
                  if (validPhoto.caption != null &&
                      validPhoto.caption!.trim().isNotEmpty)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        color: const Color(0xAA0F172A),
                        child: Text(
                          validPhoto.caption!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: StreetEyeTypography.caption.copyWith(
                            color: StreetEyeColors.inkOnDark,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: StreetEyeSpacing.lg),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Đóng'),
          ),
        ),
      ],
    );
  }
}

class _ClusterContent extends StatelessWidget {
  const _ClusterContent({
    required this.cluster,
    this.onZoomToCluster,
    this.onHazardTap,
  });

  final HazardCluster cluster;
  final VoidCallback? onZoomToCluster;
  final ValueChanged<EnrichedHazard>? onHazardTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SheetHandle(),
        Row(
          children: [
            Expanded(
              child: Text(
                '${cluster.hazards.length} điểm nguy hiểm gần nhau',
                style: StreetEyeTypography.titleLarge,
              ),
            ),
            if (onZoomToCluster != null)
              TextButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  onZoomToCluster!();
                },
                icon: const Icon(Icons.zoom_in_rounded, size: 20),
                label: const Text('Phóng to'),
              ),
          ],
        ),
        const SizedBox(height: StreetEyeSpacing.sm),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: cluster.hazards.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final h = cluster.hazards[index];
              final hasPhoto = h.photos.any((p) => !p.isExpired(DateTime.now().toUtc()));
              return ListTile(
                key: ValueKey(h.id),
                contentPadding: const EdgeInsets.symmetric(vertical: 4),
                leading: CircleAvatar(
                  backgroundColor: h.category.softColor,
                  child: Icon(h.category.icon, color: h.category.color, size: 20),
                ),
                title: Text(
                  h.category.labelVi,
                  style: StreetEyeTypography.titleMedium,
                ),
                subtitle: Text(
                  '${h.roadRef ?? 'Trên tuyến'} · ${h.verificationStatusLabelVi}',
                  style: StreetEyeTypography.caption,
                ),
                trailing: Icon(
                  hasPhoto
                      ? Icons.photo_camera_outlined
                      : Icons.chevron_right_rounded,
                  size: 18,
                  color: hasPhoto
                      ? StreetEyeColors.primaryBlue
                      : StreetEyeColors.inkSecondary,
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  if (onHazardTap != null) {
                    onHazardTap!(h);
                    return;
                  }
                  HazardDetailSheet.show(
                    context,
                    cluster: HazardCluster(
                      id: h.id,
                      center: h.location,
                      hazards: [h],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.bgColor,
    required this.inkColor,
  });

  final String label;
  final Color bgColor;
  final Color inkColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: StreetEyeRadii.pillRadius,
      ),
      child: Text(
        label,
        style: StreetEyeTypography.caption.copyWith(
          color: inkColor,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

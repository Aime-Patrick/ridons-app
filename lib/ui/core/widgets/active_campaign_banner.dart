import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:dio/dio.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../domain/models/app_campaign.dart';
import '../../../domain/models/app_role.dart';
import '../providers/session_providers.dart';
import '../theme/ridons_colors.dart';

class ActiveCampaignBanner extends ConsumerWidget {
  const ActiveCampaignBanner({
    super.key,
    required this.role,
    this.maxItems = 1,
  });

  final AppRole role;
  final int maxItems;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accountId = ref.watch(authSessionProvider).asData?.value?.user.id;
    if (accountId == null) return const SizedBox.shrink();
    final campaigns = ref.watch(activeCampaignsProvider(role));
    return campaigns.maybeWhen(
      data: (items) => items.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Column(
                children: [
                  for (final campaign in items.take(maxItems))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _CampaignCard(
                        campaign: campaign,
                        role: role,
                        accountId: accountId,
                      ),
                    ),
                ],
              ),
            ),
      orElse: () => const SizedBox.shrink(),
    );
  }
}

class _CampaignCard extends ConsumerStatefulWidget {
  const _CampaignCard({
    required this.campaign,
    required this.role,
    required this.accountId,
  });

  final AppCampaign campaign;
  final AppRole role;
  final String accountId;

  @override
  ConsumerState<_CampaignCard> createState() => _CampaignCardState();
}

class _CampaignCardState extends ConsumerState<_CampaignCard> {
  bool _claiming = false;
  String? _claimedCode;

  AppCampaign get campaign => widget.campaign;

  Future<void> _openLink() async {
    final rawUrl = campaign.ctaUrl;
    if (rawUrl == null) return;
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Campaign links are optional; a launcher failure must not affect a ride.
    }
  }

  Future<void> _claimOffer() async {
    setState(() => _claiming = true);
    try {
      final result = await ref.read(campaignApiProvider).claim(campaign.id);
      if (mounted) setState(() => _claimedCode = result.code);
      ref
          .read(campaignApiProvider)
          .invalidate(widget.role, accountId: widget.accountId);
      ref.invalidate(activeCampaignsProvider(widget.role));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'campaign_claim_success'.tr(namedArgs: {'code': result.code}),
          ),
        ),
      );
    } on DioException catch (error) {
      final responseError = (error.response?.data is Map)
          ? (error.response!.data as Map)['error']?.toString()
          : null;
      ref
          .read(campaignApiProvider)
          .invalidate(widget.role, accountId: widget.accountId);
      ref.invalidate(activeCampaignsProvider(widget.role));
      if (!mounted) return;
      final message = responseError == 'campaign_claim_limit_reached'
          ? 'campaign_claim_full'.tr()
          : 'campaign_claim_failed'.tr();
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('campaign_claim_failed'.tr())));
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final claimedCode = _claimedCode ?? campaign.claimCode;
    return Material(
      color: colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: campaign.ctaUrl == null ? null : _openLink,
        child: Row(
          children: [
            if (campaign.imageUrl != null)
              SizedBox(
                width: 86,
                height: 100,
                child: Image.network(
                  campaign.imageUrl!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const _CampaignImageFallback(),
                ),
              )
            else
              const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 13,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      campaign.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colorScheme.onSurface,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      campaign.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                    if (campaign.ctaLabel != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        campaign.ctaLabel!,
                        style: const TextStyle(
                          color: RidonsColors.primary,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    if (campaign.claimLimit != null) ...[
                      const SizedBox(height: 8),
                      if ((campaign.isClaimed || claimedCode != null) &&
                          claimedCode != null)
                        Row(
                          children: [
                            const Icon(
                              Icons.verified_rounded,
                              size: 16,
                              color: RidonsColors.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'campaign_claimed_code'.tr(
                                  namedArgs: {'code': claimedCode},
                                ),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'copy'.tr(),
                              visualDensity: VisualDensity.compact,
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: claimedCode),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('campaign_code_copied'.tr()),
                                  ),
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 16),
                            ),
                          ],
                        )
                      else if (campaign.claimedCount >= campaign.claimLimit!)
                        Text(
                          'campaign_claim_full'.tr(),
                          style: TextStyle(
                            color: colorScheme.error,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        )
                      else
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton(
                            onPressed: _claiming ? null : _claimOffer,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                            ),
                            child: _claiming
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Text('claim_campaign_offer'.tr()),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (campaign.ctaUrl != null)
              const Padding(
                padding: EdgeInsets.only(right: 12),
                child: Icon(Icons.arrow_forward_ios_rounded, size: 15),
              ),
          ],
        ),
      ),
    );
  }
}

class _CampaignImageFallback extends StatelessWidget {
  const _CampaignImageFallback();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Center(
      child: Icon(Icons.campaign_outlined, color: RidonsColors.primary),
    ),
  );
}

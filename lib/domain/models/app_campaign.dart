class AppCampaign {
  const AppCampaign({
    required this.id,
    required this.title,
    required this.body,
    this.imageUrl,
    this.ctaLabel,
    this.ctaUrl,
    this.claimLimit,
    this.claimedCount = 0,
    this.isClaimed = false,
    this.claimCode,
  });

  final String id;
  final String title;
  final String body;
  final String? imageUrl;
  final String? ctaLabel;
  final String? ctaUrl;
  final int? claimLimit;
  final int claimedCount;
  final bool isClaimed;
  final String? claimCode;

  factory AppCampaign.fromJson(Map<String, dynamic> json) {
    String? optionalString(String key) {
      final value = json[key]?.toString().trim();
      return value == null || value.isEmpty ? null : value;
    }

    return AppCampaign(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      imageUrl: optionalString('imageUrl'),
      ctaLabel: optionalString('ctaLabel'),
      ctaUrl: optionalString('ctaUrl'),
      claimLimit: json['claimLimit'] is num
          ? (json['claimLimit'] as num).toInt()
          : null,
      claimedCount: json['claimedCount'] is num
          ? (json['claimedCount'] as num).toInt()
          : 0,
      isClaimed: json['isClaimed'] == true,
      claimCode: optionalString('claimCode'),
    );
  }
}

class CampaignClaimResult {
  const CampaignClaimResult({
    required this.code,
    required this.claimedCount,
    required this.claimLimit,
    required this.alreadyClaimed,
  });

  final String code;
  final int claimedCount;
  final int claimLimit;
  final bool alreadyClaimed;

  factory CampaignClaimResult.fromJson(Map<String, dynamic> json) =>
      CampaignClaimResult(
        code: json['code']?.toString() ?? '',
        claimedCount: (json['claimedCount'] as num?)?.toInt() ?? 0,
        claimLimit: (json['claimLimit'] as num?)?.toInt() ?? 0,
        alreadyClaimed: json['alreadyClaimed'] == true,
      );
}

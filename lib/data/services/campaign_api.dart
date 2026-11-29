import '../../domain/models/app_campaign.dart';
import '../../domain/models/app_role.dart';
import 'api_client.dart';

class CampaignApi {
  CampaignApi(this._api);

  final ApiClient _api;
  final Map<String, List<AppCampaign>> _cache = {};
  final Map<String, DateTime> _cachedAt = {};
  final Map<String, Future<List<AppCampaign>>> _inFlight = {};

  Future<List<AppCampaign>> activeFor(
    AppRole role, {
    required String accountId,
  }) {
    final cacheKey = '${role.name}:$accountId';
    final cached = _cache[cacheKey];
    final cachedAt = _cachedAt[cacheKey];
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(minutes: 3)) {
      return Future.value(cached);
    }
    return _inFlight[cacheKey] ??= _load(role, cacheKey).whenComplete(() {
      _inFlight.remove(cacheKey);
    });
  }

  void invalidate(AppRole role, {required String accountId}) {
    final cacheKey = '${role.name}:$accountId';
    _cache.remove(cacheKey);
    _cachedAt.remove(cacheKey);
  }

  Future<CampaignClaimResult> claim(String campaignId) async {
    final response = await _api.dio.post<Map<String, dynamic>>(
      '/campaigns/${Uri.encodeComponent(campaignId)}/claim',
    );
    final claim = response.data?['claim'];
    if (claim is! Map) {
      throw const FormatException('Campaign claim response is invalid.');
    }
    return CampaignClaimResult.fromJson(Map<String, dynamic>.from(claim));
  }

  Future<List<AppCampaign>> _load(AppRole role, String cacheKey) async {
    final response = await _api.dio.get<Map<String, dynamic>>(
      '/campaigns/active',
    );
    final data = response.data?['data'];
    if (data is! List) {
      throw const FormatException('Campaign response is invalid.');
    }
    final campaigns = data
        .whereType<Map>()
        .map((item) => AppCampaign.fromJson(Map<String, dynamic>.from(item)))
        .where(
          (campaign) => campaign.id.isNotEmpty && campaign.title.isNotEmpty,
        )
        .toList(growable: false);
    _cache[cacheKey] = campaigns;
    _cachedAt[cacheKey] = DateTime.now();
    return campaigns;
  }
}

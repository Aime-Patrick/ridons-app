import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

import '../../../../data/config/api_errors.dart';
import '../../../../data/services/support_api.dart';

/// Submits an account-deletion request through the existing authenticated
/// support workflow. The account is not removed until Support processes it.
class AccountDeletionViewModel extends ChangeNotifier {
  AccountDeletionViewModel(this._supportApi);

  final SupportApi _supportApi;
  bool _isSubmitting = false;

  bool get isSubmitting => _isSubmitting;

  Future<SupportTicketCreated> submitRequest({
    required bool hasDriverAccess,
  }) async {
    if (_isSubmitting) throw StateError('deletion_request_in_progress');

    _isSubmitting = true;
    notifyListeners();
    try {
      try {
        return await _supportApi.createTicket(
          subject: 'Account deletion request',
          category: 'account_deletion',
          priority: 'high',
          body: [
            'The signed-in user requests permanent deletion of their Ridons account and associated personal data.',
            if (hasDriverAccess)
              'The account has driver access. The user has been advised to export any trip and earnings records they need before deletion.',
            'Please verify and process this request according to the published account deletion and data retention policy.',
          ].join('\n\n'),
        );
      } on DioException catch (error) {
        throw AccountDeletionRequestException(
          errorCodeOf(error) ?? 'request_failed',
        );
      } on StateError catch (error) {
        throw AccountDeletionRequestException(error.message.toString());
      }
    } finally {
      _isSubmitting = false;
      notifyListeners();
    }
  }
}

class AccountDeletionRequestException implements Exception {
  const AccountDeletionRequestException(this.code);

  final String code;
}

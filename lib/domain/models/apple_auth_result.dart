import 'session_user.dart';

class AppleAuthResult {
  const AppleAuthResult({this.session, this.pendingToken});

  final AuthSession? session;
  final String? pendingToken;

  bool get requiresPhone => pendingToken != null && pendingToken!.isNotEmpty;
}

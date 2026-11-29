import 'dart:math';

import 'package:sign_in_with_apple/sign_in_with_apple.dart';

class AppleIdentityCredential {
  const AppleIdentityCredential({
    required this.identityToken,
    required this.nonce,
    required this.authorizationCode,
    this.firstName,
    this.lastName,
  });

  final String identityToken;
  final String nonce;
  final String authorizationCode;
  final String? firstName;
  final String? lastName;
}

class AppleSignInService {
  static const _nonceCharacters =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';

  String _randomNonce([int length = 32]) {
    final random = Random.secure();
    return List.generate(
      length,
      (_) => _nonceCharacters[random.nextInt(_nonceCharacters.length)],
    ).join();
  }

  Future<AppleIdentityCredential?> signIn() async {
    final nonce = _randomNonce();
    final state = _randomNonce();
    final AuthorizationCredentialAppleID credential;
    try {
      credential = await SignInWithApple.getAppleIDCredential(
        scopes: const [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: nonce,
        state: state,
      );
    } on SignInWithAppleAuthorizationException catch (error) {
      if (error.code == AuthorizationErrorCode.canceled) return null;
      rethrow;
    }
    final token = credential.identityToken;
    if (token == null || token.isEmpty) {
      throw StateError('Apple did not return an identity token.');
    }
    if (credential.state != state) {
      throw StateError('Apple sign-in state did not match.');
    }
    final authorizationCode = credential.authorizationCode;
    if (authorizationCode == null || authorizationCode.isEmpty) {
      throw StateError('Apple did not return an authorization code.');
    }
    return AppleIdentityCredential(
      identityToken: token,
      nonce: nonce,
      authorizationCode: authorizationCode,
      firstName: credential.givenName?.trim(),
      lastName: credential.familyName?.trim(),
    );
  }
}

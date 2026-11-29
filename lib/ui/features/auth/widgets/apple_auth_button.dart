import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';

class AppleAuthButton extends StatelessWidget {
  const AppleAuthButton({
    required this.onPressed,
    required this.text,
    this.isLoading = false,
    super.key,
  });

  final VoidCallback onPressed;
  final String text;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return const SizedBox.shrink();
    }

    return Opacity(
      opacity: isLoading ? 0.65 : 1,
      child: SignInWithAppleButton(
        onPressed: isLoading ? null : onPressed,
        text: text,
        height: 50,
        style: Theme.of(context).brightness == Brightness.dark
            ? SignInWithAppleButtonStyle.whiteOutlined
            : SignInWithAppleButtonStyle.black,
        borderRadius: const BorderRadius.all(Radius.circular(28)),
      ),
    );
  }
}

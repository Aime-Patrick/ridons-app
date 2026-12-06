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

    // The Apple button scales its label to 43% of its height (24px at 56px),
    // while Ridons' shared buttons use the smaller Material label style.
    // Preserve the user's system text scale but normalize Apple's base size.
    const buttonHeight = 56.0;
    final systemScale = MediaQuery.textScalerOf(context).scale(1);
    final appleBaseFontSize = buttonHeight * 0.43;
    final ridonsButtonFontSize = Theme.of(context).textTheme.labelLarge?.fontSize ?? 14;
    final appleTextScale = systemScale * ridonsButtonFontSize / appleBaseFontSize;

    return Opacity(
      opacity: isLoading ? 0.65 : 1,
      child: SizedBox(
        width: double.infinity,
        height: buttonHeight,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(appleTextScale),
          ),
          child: SignInWithAppleButton(
            onPressed: isLoading ? null : onPressed,
            text: text,
            height: buttonHeight,
            style: Theme.of(context).brightness == Brightness.dark
                ? SignInWithAppleButtonStyle.black
                : SignInWithAppleButtonStyle.white,
            borderRadius: const BorderRadius.all(Radius.circular(100)),
          ),
        ),
      ),
    );
  }
}

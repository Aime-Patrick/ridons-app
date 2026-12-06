import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../../data/config/api_config.dart';
import '../../../domain/models/app_role.dart';
import 'widgets/apple_auth_button.dart';
import '../../core/providers/app_role_provider.dart';
import '../../core/providers/session_providers.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/ridons_colors.dart';
import '../../core/widgets/widgets.dart';

/// Entry screen for phone-only account creation.
class SignUpView extends ConsumerStatefulWidget {
  const SignUpView({super.key});

  @override
  ConsumerState<SignUpView> createState() => _SignUpViewState();
}

class _SignUpViewState extends ConsumerState<SignUpView> {
  late final TapGestureRecognizer _termsRecognizer;
  late final TapGestureRecognizer _privacyRecognizer;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshLegalPolicyConfig());
    _termsRecognizer = TapGestureRecognizer()
      ..onTap = () => _openLegal(RidonsEnv.termsUrl);
    _privacyRecognizer = TapGestureRecognizer()
      ..onTap = () => _openLegal(RidonsEnv.privacyUrl);
  }

  Future<void> _refreshLegalPolicyConfig() async {
    await RidonsEnv.refreshLegalPolicyConfig();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _termsRecognizer.dispose();
    _privacyRecognizer.dispose();
    super.dispose();
  }

  Future<void> _openLegal(String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) RidonsNotice.info(context, 'could_not_open_link'.tr());
    }
  }

  Future<void> _continue() async {
    await _refreshLegalPolicyConfig();
    if (!mounted) return;
    ref.read(authViewModelProvider).setSignupConsent(accepted: true);
    context.push(AppRoutes.signInPhone);
  }

  Future<void> _continueWithGoogle() async {
    await _refreshLegalPolicyConfig();
    if (!mounted) return;
    final vm = ref.read(authViewModelProvider);
    vm.setSignupConsent(accepted: true);
    final session = await vm.signInWithGoogle(
      role: ref.read(appRoleProvider) ?? AppRole.passenger,
    );
    if (!mounted) return;
    if (vm.googlePhoneLinkToken != null) {
      context.push(AppRoutes.signInPhone);
      return;
    }
    if (session != null) {
      await ref.read(authSessionProvider.notifier).setSession(session);
      ref.read(appRoleProvider.notifier).state = session.user.role;
      if (mounted) {
        context.go(
          session.needsProfile ? AppRoutes.signUpAccount : AppRoutes.home,
        );
      }
      return;
    }
    if (vm.errorMessage != null) {
      RidonsNotice.error(context, vm.errorMessage!.tr());
    }
  }

  Future<void> _continueWithApple() async {
    await _refreshLegalPolicyConfig();
    if (!mounted) return;
    final vm = ref.read(authViewModelProvider);
    vm.setSignupConsent(accepted: true);
    final session = await vm.signInWithApple(
      role: ref.read(appRoleProvider) ?? AppRole.passenger,
    );
    if (!mounted) return;
    if (vm.applePhoneLinkToken != null) {
      context.push(AppRoutes.signInPhone);
      return;
    }
    if (session != null) {
      await ref.read(authSessionProvider.notifier).setSession(session);
      ref.read(appRoleProvider.notifier).state = session.user.role;
      if (mounted) {
        context.go(
          session.needsProfile ? AppRoutes.signUpAccount : AppRoutes.home,
        );
      }
      return;
    }
    if (vm.errorMessage != null) {
      RidonsNotice.error(context, vm.errorMessage!.tr());
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authViewModelProvider, (previous, next) {
      final notice = next.takePendingSignUpNotice();
      if (notice == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) RidonsNotice.error(context, notice);
      });
    });

    final dark = Theme.of(context).brightness == Brightness.dark;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: context.ridonsOverlay,
      child: Scaffold(
        backgroundColor: context.ridonsPage,
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 28),
                AspectRatio(
                  aspectRatio: 368 / 268,
                  child: SvgPicture.asset(
                    'assets/brand/Sign-up.svg',
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    colorMapper: dark ? const _SignupArtColorMapper() : null,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'fair_deals_tagline'.tr(),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: context.ridonsInk,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'choose_ride_tagline'.tr(),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: context.ridonsMuted,
                    fontWeight: FontWeight.w400,
                    fontSize: 16,
                    height: 19 / 16,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 18),
                RidonsButton(label: 'continue', onPressed: _continue),
                const SizedBox(height: 8),
                Consumer(
                  builder: (context, ref, _) {
                    final vm = ref.watch(authViewModelProvider);
                    return RidonsButton(
                      label: 'continue_with_google',
                      variant: RidonsButtonVariant.outline,
                      isLoading: vm.googleSigningIn,
                      leading: SvgPicture.asset(
                        'assets/brand/google_g.svg',
                        width: 20,
                        height: 20,
                      ),
                      onPressed: _continueWithGoogle,
                    );
                  },
                ),
                const SizedBox(height: 12),
                Consumer(
                  builder: (context, ref, _) {
                    final vm = ref.watch(authViewModelProvider);
                    return AppleAuthButton(
                      text: 'continue_with_apple'.tr(),
                      isLoading: vm.appleSigningIn,
                      onPressed: _continueWithApple,
                    );
                  },
                ),
                const SizedBox(height: 22),
                Center(
                  child: GestureDetector(
                    onTap: () {
                      context.push(AppRoutes.signInPhone);
                    },
                    child: Text.rich(
                      TextSpan(
                        text: 'already_have_account'.tr(),
                        style: TextStyle(
                          color: context.ridonsInk,
                          fontWeight: FontWeight.w400,
                          fontSize: 16,
                          height: 19 / 16,
                          letterSpacing: 16 * 0.005,
                        ),
                        children: [
                          TextSpan(
                            text: 'sign_in'.tr(),
                            style: TextStyle(
                              color: RidonsColors.primary,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              height: 19 / 16,
                              letterSpacing: 16 * 0.005,
                            ),
                          ),
                        ],
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text.rich(
                  TextSpan(
                    text: 'by_continuing'.tr(),
                    style: TextStyle(
                      color: context.ridonsMuted,
                      fontSize: 13,
                      height: 18 / 13,
                    ),
                    children: [
                      TextSpan(
                        text: 'signup_terms_of_use'.tr(),
                        recognizer: _termsRecognizer,
                        style: const TextStyle(
                          color: RidonsColors.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                      TextSpan(text: 'consent_joiner'.tr()),
                      TextSpan(
                        text: 'privacy_policy'.tr(),
                        recognizer: _privacyRecognizer,
                        style: const TextStyle(
                          color: RidonsColors.primary,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                      TextSpan(text: 'signup_consent_end'.tr()),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SignupArtColorMapper extends ColorMapper {
  const _SignupArtColorMapper();

  @override
  Color substitute(
    String? id,
    String elementName,
    String attributeName,
    Color color,
  ) {
    if (color.r > 0.63 && color.g < 0.35 && color.b < 0.35) {
      return color;
    }
    final luminance = color.computeLuminance();
    if (luminance < 0.12) {
      return color;
    }
    if (luminance > 0.72) {
      return const Color(0xFF1E293B);
    }
    if (luminance > 0.45) {
      return const Color(0xFF334155);
    }
    return Color.lerp(color, const Color(0xFF0B1220), 0.55)!;
  }
}

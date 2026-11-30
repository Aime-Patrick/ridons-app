import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../domain/models/app_role.dart';
import '../../core/providers/app_role_provider.dart';
import '../../core/providers/session_providers.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/ridons_colors.dart';
import '../../core/widgets/widgets.dart';
import 'view_models/auth_view_model.dart';

/// Unified auth flow — one phone screen for both new and returning users.
class SignInView extends ConsumerStatefulWidget {
  const SignInView({super.key, this.showCode = false});

  final bool showCode;

  @override
  ConsumerState<SignInView> createState() => _SignInViewState();
}

class _SignInViewState extends ConsumerState<SignInView> {
  late final TextEditingController _phoneController;

  @override
  void initState() {
    super.initState();
    _phoneController = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final countriesCtrl = ref.read(phoneCountriesProvider);
      if (!countriesCtrl.loaded) {
        countriesCtrl.syncOnStartup();
      } else {
        ref
            .read(authViewModelProvider)
            .syncAllowedCountries(countriesCtrl.config);
      }
      if (widget.showCode) {
        final phone = ref.read(authViewModelProvider).pendingPhone;
        if (phone.isEmpty && mounted) {
          context.go(AppRoutes.signInPhone);
        }
      }
    });
  }

  @override
  void dispose() {
    _phoneController.dispose();
    super.dispose();
  }

  AppRole get _role => ref.read(appRoleProvider) ?? AppRole.passenger;

  Future<void> _continueToCode() async {
    final vm = ref.read(authViewModelProvider);
    final sent = await vm.sendCode(_phoneController.text, role: _role);
    if (!mounted) return;
    if (!sent) {
      final error = vm.errorMessage;
      if (error == 'google_link_session_expired' ||
          error == 'apple_link_session_expired') {
        vm.resetExpiredSocialLink(error!);
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(AppRoutes.signUp);
        }
      }
      return;
    }
    context.push(AppRoutes.signInCode);
  }

  Future<void> _verify() async {
    final vm = ref.read(authViewModelProvider);
    final session = await vm.verifyCode(role: _role);
    if (!mounted || session == null) return;
    await ref.read(authSessionProvider.notifier).setSession(session);
    ref.read(appRoleProvider.notifier).state = session.user.role;
    if (!mounted) return;
    context.go(session.needsProfile ? AppRoutes.signUpAccount : AppRoutes.home);
  }

  TextStyle _bodyStyle({
    required Color color,
    FontWeight weight = FontWeight.w400,
  }) {
    return TextStyle(
      color: color,
      fontSize: 16,
      fontWeight: weight,
      height: 1.1875,
      letterSpacing: 0.08,
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authViewModelProvider, (previous, next) {
      final startedLoading =
          (next.sending && previous?.sending != true) ||
          (next.verifying && previous?.verifying != true);
      if (startedLoading) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
    });
    final vm = ref.watch(authViewModelProvider);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: context.ridonsOverlay,
      child: Scaffold(
        backgroundColor: context.ridonsPage,
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          backgroundColor: context.ridonsPage,
          elevation: 0,
          automaticallyImplyLeading: false,
          systemOverlayStyle: context.ridonsOverlay,
          leading: IconButton(
            onPressed: () => context.go(
              widget.showCode ? AppRoutes.signInPhone : AppRoutes.signUp,
            ),
            padding: const EdgeInsets.all(8),
            icon: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: context.ridonsLine),
              ),
              child: Icon(
                Icons.chevron_left_rounded,
                size: 26,
                color: context.ridonsInk,
              ),
            ),
          ),
        ),
        body: SafeArea(
          child: AnimatedPadding(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final keyboardIsOpen =
                    MediaQuery.viewInsetsOf(context).bottom > 0;
                final minHeight = constraints.maxHeight > 32
                    ? constraints.maxHeight - 32
                    : 0.0;

                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: minHeight),
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      alignment: keyboardIsOpen
                          ? Alignment.topCenter
                          : Alignment.center,
                      child: SizedBox(
                        width: double.infinity,
                        child: widget.showCode
                            ? _buildCodeStep(context, vm)
                            : _buildPhoneStep(context, vm),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPhoneStep(BuildContext context, AuthViewModel vm) {
    final countriesCtrl = ref.watch(phoneCountriesProvider);
    vm.syncAllowedCountries(countriesCtrl.config);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        _buildHeading('enter_your_number'.tr(), centered: true),
        const SizedBox(height: 8),
        Text(
          vm.googlePhoneLinkToken != null || vm.applePhoneLinkToken != null
              ? 'verify_phone_to_finish_social_signup'.tr()
              : 'verification_code_sent'.tr(),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: context.ridonsMuted,
            fontWeight: FontWeight.w400,
            fontSize: 14,
            height: 18 / 14,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 20),
        RidonsPhoneField(
          controller: _phoneController,
          countries: countriesCtrl.countries,
          selectedCountry: vm.selectedCountry,
          onCountryChanged: vm.setSelectedCountry,
          onChanged: vm.updatePhoneInput,
          autofocus: true,
          enabled: !vm.sending,
        ),
        if (vm.errorMessage != null) ...[
          const SizedBox(height: 12),
          Text(
            vm.errorMessage!.tr(),
            textAlign: TextAlign.center,
            style: const TextStyle(color: RidonsColors.primary, fontSize: 13),
          ),
        ],
        const SizedBox(height: 16),
        RidonsButton(
          label: 'continue',
          isLoading: vm.sending,
          onPressed: _continueToCode,
        ),
      ],
    );
  }

  Widget _buildCodeStep(BuildContext context, AuthViewModel vm) {
    final resendIn = vm.resendInSec;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeading('enter_the_code'.tr()),
        const SizedBox(height: 24),
        Text(
          vm.testOtpMode
              ? '${'test_otp_no_sms'.tr()}\n${vm.displayPhone}'
              : '${'verification_code_sent_short'.tr()}\n${vm.displayPhone}',
          style: TextStyle(
            color: context.ridonsInk,
            fontWeight: FontWeight.w400,
            fontSize: 16,
            height: 19 / 16,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 18),
        RidonsOtpField(
          enabled: !vm.verifying && !vm.sending,
          hasError: vm.errorMessage != null,
          onChanged: vm.updateOtp,
          onCompleted: (_) => _verify(),
        ),
        if (vm.errorMessage != null) ...[
          const SizedBox(height: 12),
          Text(
            vm.errorMessage!.tr(),
            style: const TextStyle(color: RidonsColors.primary, fontSize: 13),
          ),
        ],
        const SizedBox(height: 16),
        RidonsButton(
          label: 'continue',
          isLoading: vm.verifying,
          onPressed: _verify,
        ),
        const SizedBox(height: 14),
        if (resendIn > 0)
          Text.rich(
            TextSpan(
              text: 'resend_in'.tr(),
              style: _bodyStyle(color: context.ridonsInk),
              children: [
                TextSpan(
                  text: '$resendIn',
                  style: _bodyStyle(
                    color: context.ridonsInk,
                    weight: FontWeight.w700,
                  ),
                ),
                TextSpan(
                  text: 's',
                  style: _bodyStyle(color: context.ridonsInk),
                ),
              ],
            ),
          )
        else
          TextButton(
            onPressed: () => vm.resend(role: _role),
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 40),
            ),
            child: Text(
              'resend_code'.tr(),
              style: _bodyStyle(
                color: RidonsColors.primary,
                weight: FontWeight.w700,
              ),
            ),
          ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Divider(height: 1),
        ),
        TextButton(
          onPressed: () => context.go(AppRoutes.signInPhone),
          style: TextButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 40),
          ),
          child: Text(
            'try_different_method'.tr(),
            style: _bodyStyle(color: RidonsColors.primary),
          ),
        ),
      ],
    );
  }

  Widget _buildHeading(String text, {bool centered = false}) {
    return Text(
      text,
      textAlign: centered ? TextAlign.center : TextAlign.left,
      style: TextStyle(
        color: context.ridonsInk,
        fontSize: 24,
        fontWeight: FontWeight.w700,
        height: 1.1,
      ),
    );
  }
}

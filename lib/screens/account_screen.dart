import 'package:url_launcher/url_launcher.dart';
import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:provider/provider.dart';
import '../services/account_service.dart';
import '../widgets/app_ui.dart';

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key});
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final email = TextEditingController(), password = TextEditingController();
  bool busy = false;
  String? message;
  String mode = 'login';
  StreamSubscription<List<PurchaseDetails>>? _purchases;
  static const productId = String.fromEnvironment(
    'SUBSCRIPTION_PRODUCT_ID',
    defaultValue: 'casecraft_monthly',
  );

  @override
  void initState() {
    super.initState();
    _purchases = InAppPurchase.instance.purchaseStream.listen(
      _process,
      onError: (_) {
        if (mounted) {
          setState(
            () => message = 'Store unavailable. Restore purchases to retry.',
          );
        }
      },
    );
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    _purchases?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => message = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _process(List<PurchaseDetails> purchases) async {
    final account = context.read<AccountService>();
    for (final purchase in purchases) {
      if (purchase.status == PurchaseStatus.pending) {
        if (mounted) setState(() => message = 'Payment pending in the store.');
        continue;
      }
      if (purchase.status == PurchaseStatus.error ||
          purchase.status == PurchaseStatus.canceled) {
        if (mounted) {
          setState(
            () => message = purchase.status == PurchaseStatus.canceled
                ? 'Purchase canceled.'
                : 'Purchase failed. Try restoring purchases.',
          );
        }
        continue;
      }
      if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        try {
          final token = Platform.isIOS
              ? purchase.purchaseID
              : purchase.verificationData.serverVerificationData;
          if (token == null || token.isEmpty) {
            throw const ServiceError(
              'Store did not provide a purchase reference.',
            );
          }
          await account.verifyPurchase(
            provider: Platform.isIOS ? 'apple' : 'google',
            token: token,
            product: purchase.productID,
          );
          if (purchase.pendingCompletePurchase) {
            await InAppPurchase.instance.completePurchase(purchase);
          }
          if (mounted) setState(() => message = 'Subscription verified.');
        } catch (e) {
          if (mounted) setState(() => message = '$e');
        }
      }
    }
  }

  Future<void> _buy() async {
    final account = context.read<AccountService>();
    if (!await InAppPurchase.instance.isAvailable()) {
      throw const ServiceError('Store billing unavailable on this device.');
    }
    final response = await InAppPurchase.instance.queryProductDetails({
      productId,
    });
    if (response.error != null || response.productDetails.isEmpty) {
      throw const ServiceError(
        'Subscription product awaits store configuration.',
      );
    }
    final product = response.productDetails.first;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Monthly subscription'),
        content: Text(
          '${product.price} per month. Renews automatically until canceled in your store settings. Viewing and export remain available after expiry.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Continue to store'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await InAppPurchase.instance.buyNonConsumable(
        purchaseParam: PurchaseParam(
          productDetails: product,
          applicationUserName: account.accountId,
        ),
      );
    }
  }

  Future<void> _delete() async {
    final account = context.read<AccountService>();
    password.clear();
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Delete service account?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'This signs out your account. Phone records remain encrypted here. Back up first: a deleted account cannot reopen this workspace. Cancel store billing separately.',
              ),
              TextField(
                controller: password,
                obscureText: true,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Confirm account password',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Delete account'),
          ),
        ],
      ),
    );
    if (yes == true) await account.deleteAccount(password.text);
    password.clear();
  }

  @override
  Widget build(BuildContext context) {
    final account = context.watch<AccountService>();
    return Scaffold(
      appBar: AppBar(title: const Text('Account & subscription')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: BrandMark(size: 64),
                ),
                const SizedBox(height: 24),
                Text(
                  account.signedIn
                      ? 'Your private workspace.'
                      : 'Welcome to CaseCraft.',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Cases, clients, fees and notes stay on this phone. Only your account and subscription connect to the service.',
                ),
                if (!account.configured)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Pre-release: service address and verification key are not configured. Your records are never uploaded.',
                    ),
                  ),
                if (message != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      message!,
                      semanticsLabel: message,
                      style: const TextStyle(color: danger),
                    ),
                  ),
                if (!account.signedIn) ...[
                  const SizedBox(height: 24),
                  TextField(
                    controller: email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    autocorrect: false,
                    maxLength: 254,
                    decoration: fieldDecoration('Email'),
                  ),
                  if (mode != 'forgot')
                    TextField(
                      controller: password,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      maxLength: 128,
                      autofillHints: [
                        mode == 'login'
                            ? AutofillHints.password
                            : AutofillHints.newPassword,
                      ],
                      decoration: fieldDecoration('Password (12+ characters)'),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => _run(() async {
                            if (mode == 'login') {
                              await account.login(email.text, password.text);
                              password.clear();
                            } else {
                              final result = await account.request(
                                'POST',
                                mode == 'register'
                                    ? '/auth/register'
                                    : '/auth/forgot-password',
                                {
                                  'email': email.text.trim(),
                                  if (mode == 'register')
                                    'password': password.text,
                                },
                              );
                              if (mounted) {
                                setState(
                                  () => message = result['message'] as String?,
                                );
                              }
                              password.clear();
                            }
                          }),
                    child: Text(
                      busy
                          ? 'Please wait…'
                          : mode == 'login'
                          ? 'Sign in'
                          : mode == 'register'
                          ? 'Create account'
                          : 'Send recovery link',
                    ),
                  ),
                  Wrap(
                    spacing: 10,
                    children: [
                      for (final entry in {
                        'login': 'Sign in',
                        'register': 'Create account',
                        'forgot': 'Forgot password?',
                      }.entries)
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => setState(() {
                                  mode = entry.key;
                                  message = null;
                                  password.clear();
                                }),
                          child: Text(entry.value),
                        ),
                    ],
                  ),
                  const Text(
                    'Each account has a separate encrypted workspace. Phone records do not sync across devices.',
                  ),
                ] else ...[
                  const SizedBox(height: 24),
                  Text(
                    account.email ?? '',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    account.canEdit
                        ? 'Active subscription'
                        : 'Read-only access · viewing and backup available',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (account.entitlement != null)
                    Text(
                      'Verified access through ${fmtDate(account.entitlement!.expiresAt.toLocal())}',
                    ),
                  const SizedBox(height: 20),
                  const Text(
                    '₹799/month · auto-renewing subscription. Store checkout shows the final price and renewal terms. Manage cancellation in Apple App Store or Google Play.',
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy || account.canEdit
                        ? null
                        : () => _run(_buy),
                    child: const Text('Subscribe monthly'),
                  ),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => _run(
                            () => InAppPurchase.instance.restorePurchases(
                              applicationUserName: account.accountId,
                            ),
                          ),
                    child: const Text('Restore purchases'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _run(account.refresh),
                    child: const Text('Refresh subscription'),
                  ),
                  TextField(
                    controller: password,
                    obscureText: true,
                    autocorrect: false,
                    maxLength: 128,
                    decoration: fieldDecoration(
                      'Account password to renew sign-in',
                    ),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _run(() async {
                            await account.login(account.email!, password.text);
                            password.clear();
                          }),
                    child: const Text('Renew account sign-in'),
                  ),
                  const Divider(),
                  TextButton(
                    onPressed: busy ? null : () => _run(account.logout),
                    child: const Text('Sign out (records stay on this phone)'),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => _run(_delete),
                    child: const Text(
                      'Delete service account',
                      style: TextStyle(color: danger),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                const Text(
                  'Keep encrypted backups. Account recovery cannot restore lost phone records.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                if (account.configured)
                  Wrap(
                    spacing: 12,
                    children: [
                      for (final item in {
                        'Privacy policy': '/privacy',
                        'Terms': '/terms',
                        'Subscription management': '/account',
                      }.entries)
                        TextButton(
                          onPressed: () => _run(() async {
                            if (!await launchUrl(
                              Uri.parse(
                                '${AccountService.baseUrl}${item.value}',
                              ),
                              mode: LaunchMode.externalApplication,
                            )) {
                              throw const ServiceError(
                                'Could not open this page.',
                              );
                            }
                          }),
                          child: Text(item.key),
                        ),
                    ],
                  ),
                if (busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

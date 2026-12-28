import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:malclient/src/core/providers.dart';

/// Shown once right after a successful MAL login: confirms who signed in,
/// then hands off to the theme setup page.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  /// Continues onboarding to the theme setup page (freshLogin stays set
  /// until setup is done).
  void _next(BuildContext context) {
    context.go('/setup');
  }

  /// "Previous" here means "wrong account" — sign out back to the login page.
  Future<void> _previous(WidgetRef ref) async {
    await ref.read(authControllerProvider.notifier).logout();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).value?.user;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pictureUrl = user?.pictureUrl;
    final hasPic = pictureUrl != null && pictureUrl.isNotEmpty;
    final name = user?.name ?? '';
    final initial = name.isNotEmpty ? name.characters.first.toUpperCase() : '?';

    Widget avatarFallback() => CircleAvatar(
          radius: 72,
          backgroundColor: scheme.primaryContainer,
          child: Text(
            initial,
            style: TextStyle(
              fontSize: 56,
              fontWeight: FontWeight.bold,
              color: scheme.onPrimaryContainer,
            ),
          ),
        );

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  children: [
                    const Spacer(flex: 2),
                    hasPic
                        ? ClipOval(
                            child: CachedNetworkImage(
                              imageUrl: pictureUrl,
                              width: 144,
                              height: 144,
                              fit: BoxFit.cover,
                              placeholder: (_, _) => avatarFallback(),
                              errorWidget: (_, _, _) => avatarFallback(),
                            ),
                          )
                        : avatarFallback(),
                    const SizedBox(height: 24),
                    Text(
                      name.isNotEmpty ? 'Logged in as $name' : 'Logged in',
                      style: textTheme.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                    const Spacer(flex: 3),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 16,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          TextButton(
                            onPressed: () => _previous(ref),
                            child: const Text('Switch account'),
                          ),
                          TextButton(
                            onPressed: () => _next(context),
                            child: const Text('Next'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

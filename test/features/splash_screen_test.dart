import 'package:budget_tracker/features/auth/presentation/splash_screen.dart';
import 'package:budget_tracker/features/auth/providers/auth_providers.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _TestAuthNotifier extends StateNotifier<AsyncValue<AuthState>>
    implements AuthStateNotifier {
  _TestAuthNotifier()
      : super(const AsyncValue.data(
          AuthState(authMode: AuthMode.guest),
        ));

  @override
  Dio get dio => Dio();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('SplashScreen renders fallback cleanly and routes after bootstrap',
      (tester) async {
    // Nothing stored yet: the first-launch path, so the fallback shows at once.
    FlutterSecureStorage.setMockInitialValues({});
    final router = GoRouter(
      initialLocation: '/splash',
      routes: [
        GoRoute(
          path: '/splash',
          builder: (_, __) => const SplashScreen(),
        ),
        GoRoute(
          path: '/dashboard',
          builder: (_, __) => const Scaffold(body: Text('Dashboard Target')),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authStateNotifierProvider.overrideWith((_) => _TestAuthNotifier()),
          serverUrlProvider.overrideWith((_) => ''),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await tester.pump();
    await tester.pump();
    expect(find.text('CalBudget'), findsOneWidget);

    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('Dashboard Target'), findsOneWidget);
    expect(find.text('CalBudget'), findsNothing);
  });
}

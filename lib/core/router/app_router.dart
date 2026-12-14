import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/home/home_screen.dart';
import '../../features/accounts/accounts_screen.dart';
import '../../features/budgets/budgets_screen.dart';
import '../../features/operations/operations_screen.dart';
import '../../features/settings/settings_screen.dart';
import '../../features/shell/home_shell.dart';
import 'history_stub.dart' if (dart.library.js_interop) 'history_web.dart';

final _rootKey = GlobalKey<NavigatorState>();

/// Screens opened above the tabs are not part of the address. In a browser each
/// of them gets a history entry of its own, so that "back" closes the screen
/// instead of leaving the app.
class _HistoryForScreens extends NavigatorObserver {
  GoRouter? router;
  var _count = 0;

  /// The browser is closing a screen, so its entry is already gone.
  var byBrowser = false;

  /// The next address change is our own step back.
  var ownStep = false;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // Closed from inside the app: take its history entry away too.
    if (!byBrowser && route is PageRoute && route.settings is! Page) {
      ownStep = true;
      historyBack();
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final here = router?.routeInformationProvider.value.uri;
    if (here != null && route is PageRoute && route.settings is! Page) {
      SystemNavigator.routeInformationUpdated(
        uri: here.replace(queryParameters: {'open': '${++_count}'}),
      );
    }
  }
}

void _closeScreensOnBrowserBack(GoRouter router, _HistoryForScreens history) {
  var last = router.routeInformationProvider.value.uri.path;
  router.routeInformationProvider.addListener(() {
    final now = router.routeInformationProvider.value.uri.path;
    final navigator = _rootKey.currentState;
    if (history.ownStep) {
      history.ownStep = false;
      last = now;
      return;
    }
    // The tabs are covered while a screen is open, so only the browser can
    // have changed the address.
    if (navigator != null && navigator.canPop()) {
      final back = last;
      history.byBrowser = true;
      navigator.maybePop().whenComplete(() => history.byBrowser = false);
      if (now != back) {
        scheduleMicrotask(() => router.go(back));
      }
    } else {
      last = now;
    }
  });
}

final routerProvider = Provider<GoRouter>((ref) {
  final history = _HistoryForScreens();
  final router = GoRouter(
    navigatorKey: _rootKey,
    observers: [if (kIsWeb) history],
    initialLocation: '/',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            HomeShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/operations',
                builder: (context, state) => const OperationsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/accounts',
                builder: (context, state) => const AccountsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/budgets',
                builder: (context, state) => const BudgetsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
  history.router = router;
  if (kIsWeb) {
    _closeScreensOnBrowserBack(router, history);
  }
  return router;
});

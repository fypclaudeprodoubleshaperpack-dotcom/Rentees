// RentEase app. Start here.
//
// Screens are in lib/screens. The list of routes (addresses of screens) is below.
// To change colours, edit the theme at the bottom of this file.

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'layout.dart';
import 'providers.dart';
import 'screens/booking_screens.dart';
import 'screens/home_shell.dart';
import 'screens/listing_screens.dart';
import 'screens/login_screens.dart';
import 'screens/profile_screens.dart';
import 'screens/sell_screens.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await api.start();
  if (api.accessToken != null) {
    try {
      startUser = await api.me();      // still logged in from last time
    } catch (_) {}
  }
  runApp(const ProviderScope(child: RentEaseApp()));
}

final routerProvider = Provider((ref) {
  final loggedIn = ref.watch(sessionProvider.select((user) => user != null));
  return GoRouter(
    initialLocation: loggedIn ? '/' : '/login',
    redirect: (context, state) {
      final onLoginPage = state.matchedLocation == '/login' || state.matchedLocation == '/register';
      if (!loggedIn && !onLoginPage) return '/login';
      if (loggedIn && onLoginPage) return '/';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (c, s) => const LoginScreen()),
      GoRoute(path: '/register', builder: (c, s) => const RegisterScreen()),
      GoRoute(path: '/', builder: (c, s) => const HomeShell()),
      GoRoute(path: '/listing/:id', builder: (c, s) => ListingScreen(s.pathParameters['id']!)),
      GoRoute(path: '/listing/:id/book', builder: (c, s) => BookScreen(s.pathParameters['id']!)),
      GoRoute(path: '/booking/:id', builder: (c, s) => BookingScreen(s.pathParameters['id']!)),
      GoRoute(path: '/booking/:id/pay', builder: (c, s) => PayScreen(s.pathParameters['id']!)),
      GoRoute(path: '/my-listings', builder: (c, s) => const MyListingsScreen()),
      GoRoute(path: '/sell', builder: (c, s) => const ListingFormScreen(null)),
      GoRoute(path: '/sell/:id', builder: (c, s) => ListingFormScreen(s.pathParameters['id'])),
      GoRoute(path: '/profile/edit', builder: (c, s) => const EditProfileScreen()),
      GoRoute(path: '/addresses', builder: (c, s) => const AddressesScreen()),
      GoRoute(path: '/favourites', builder: (c, s) => const SavedListScreen(favourites: true)),
      GoRoute(path: '/recent', builder: (c, s) => const SavedListScreen(favourites: false)),
      GoRoute(path: '/payments', builder: (c, s) => const PaymentsScreen()),
      GoRoute(path: '/earnings', builder: (c, s) => const EarningsScreen()),
    ],
  );
});

class RentEaseApp extends ConsumerWidget {
  const RentEaseApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'RentEase',
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),
      // let the mouse drag rows and photos sideways, like a finger
      scrollBehavior: const MaterialScrollBehavior().copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      theme: theme,
      builder: (context, child) => Theme(
        data: theme.copyWith(appBarTheme: theme.appBarTheme.copyWith(centerTitle: isWide(context))),
        child: child!,
      ),
    );
  }
}

// ---------- colours and shapes of the whole app ----------

final _corners = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));

final theme = ThemeData(
  useMaterial3: true,
  colorScheme: ColorScheme.fromSeed(seedColor: green, primary: green, surface: Colors.white),
  scaffoldBackgroundColor: Colors.white,
  dividerTheme: const DividerThemeData(color: line),
  appBarTheme: const AppBarTheme(
    backgroundColor: Colors.white,
    surfaceTintColor: Colors.transparent,
    titleTextStyle: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: ink),
    iconTheme: IconThemeData(color: ink),
    shape: Border(bottom: BorderSide(color: line)),
  ),
  cardTheme: CardThemeData(
    color: Colors.white,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: const BorderSide(color: line)),
  ),
  filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: _corners, minimumSize: const Size(64, 48))),
  outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: _corners, minimumSize: const Size(64, 48))),
  inputDecorationTheme: InputDecorationTheme(
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF9DB0A7))),
  ),
);

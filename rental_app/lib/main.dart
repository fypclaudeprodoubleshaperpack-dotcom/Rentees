import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'api/rental_api.dart';
import 'app_state.dart';
import 'app_theme.dart';
import 'screens/admin/admin_shell.dart';
import 'screens/auth/id_card_required_screen.dart';
import 'screens/auth/login_screen.dart';
import 'screens/customer/customer_shell.dart';
import 'screens/renter/renter_shell.dart';

void main() {
  runApp(
    RentalApp(
      api: RentalApi(baseUrl: RentalApi.configuredUrl),
    ),
  );
}

class RentalApp extends StatelessWidget {
  const RentalApp({super.key, required this.api});

  final RentalApi api;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => AppState(api)..init(),
        ),
        ChangeNotifierProvider(
          create: (_) => ThemeModeController(),
        ),
      ],
      child: Consumer<ThemeModeController>(
        builder: (context, themeController, _) {
          return MaterialApp(
            title: 'RentEase',
            debugShowCheckedModeBanner: false,
            themeMode: themeController.mode,
            theme: _theme(Brightness.light),
            darkTheme: _theme(Brightness.dark),
            home: const _Root(),
          );
        },
      ),
    );
  }

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF16866A),
      brightness: brightness,
    );

    final isDark = brightness == Brightness.dark;

    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,

      scaffoldBackgroundColor: isDark
          ? const Color(0xFF101714)
          : const Color(0xFFF5F8F6),

      appBarTheme: AppBarTheme(
        backgroundColor: isDark
            ? const Color(0xFF101714)
            : const Color(0xFFF5F8F6),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? const Color(0xFF1A2420)
            : Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: scheme.outlineVariant,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: scheme.outlineVariant,
          ),
        ),
      ),

      cardTheme: CardThemeData(
        color: isDark
            ? const Color(0xFF1A2420)
            : Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: .65),
          ),
        ),
      ),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    if (!state.ready) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    final user = state.user;

    if (user == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          Navigator.of(context).popUntil(
            (route) => route.isFirst,
          );
        }
      });
    }

    return switch (user?.role) {
      null => const LoginScreen(),
      UserRole.admin => AdminShell(
          key: ValueKey(user!.id),
        ),
      // Renters and customers must have a government ID card on file.
      UserRole.renter || UserRole.customer when !user!.hasIdCard =>
        IdCardRequiredScreen(key: ValueKey('id${user.id}')),
      UserRole.renter => RenterShell(
          key: ValueKey(user!.id),
        ),
      UserRole.customer => CustomerShell(
          key: ValueKey(user!.id),
        ),
    };
  }
}
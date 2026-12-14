import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'api/rental_api.dart';
import 'app_state.dart';
import 'app_theme.dart';
import 'screens/admin/admin_shell.dart';
import 'screens/auth/login_screen.dart';
import 'screens/user/user_shell.dart';
import 'util/server_address.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ServerAddress.load();
  // a new server address (set on the login screen) restarts the app with it
  runApp(
    ValueListenableBuilder<String>(
      valueListenable: ServerAddress.current,
      builder: (_, url, _) => RentalApp(key: ValueKey(url), api: RentalApi(baseUrl: url)),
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

    // One account is both owner and renter (documentation 1.3.1);
    // admins get the dashboard.
    return switch (user?.role) {
      null => const LoginScreen(),
      UserRole.admin => AdminShell(key: ValueKey(user!.id)),
      UserRole.user => UserShell(key: ValueKey(user!.id)),
    };
  }
}
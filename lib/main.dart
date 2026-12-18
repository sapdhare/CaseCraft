import 'dart:async';
import 'services/account_service.dart';
import 'screens/account_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'services/notification_service.dart';
import 'services/storage_service.dart';
import 'state/app_state.dart';
import 'screens/lock_gate.dart';
import 'screens/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final account = AccountService();
  try {
    await account.init();
  } catch (_) {
    runApp(
      const _StartupError(
        'Secure account storage could not open. Restart the phone and retry.',
      ),
    );
    return;
  }
  runApp(
    ChangeNotifierProvider.value(value: account, child: const _AccountRoot()),
  );
}

class _AccountRoot extends StatelessWidget {
  const _AccountRoot();
  @override
  Widget build(BuildContext context) {
    final id = context.select<AccountService, String?>((s) => s.accountId);
    if (id == null) {
      return MaterialApp(
        title: 'CaseCraft',
        debugShowCheckedModeBanner: false,
        theme: _theme,
        home: const AccountScreen(),
      );
    }
    return _Workspace(key: ValueKey(id), accountId: id);
  }
}

class _Workspace extends StatefulWidget {
  final String accountId;
  const _Workspace({super.key, required this.accountId});
  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  late final Future<AppState> loading = _load();
  AppState? state;
  Future<AppState> _load() async {
    final account = context.read<AccountService>();
    final storage = StorageService();
    await storage.init(accountId: widget.accountId);
    final value = AppState(
      storage,
      NotificationService.instance,
      authorizeEdit: () async {
        if (account.accountId != widget.accountId) {
          throw const ServiceError('Workspace account changed.');
        }
        await account.authorizeEdit();
        if (account.accountId != widget.accountId) {
          throw const ServiceError('Workspace account changed.');
        }
      },
      writable: () => account.accountId == widget.accountId && account.canEdit,
    );
    if (!mounted) {
      await storage.close();
      throw StateError('Account changed during startup.');
    }
    await value.load();
    if (!mounted) {
      value.dispose();
      await storage.close();
      throw StateError('Account changed during startup.');
    }
    state = value;
    unawaited(account.refresh().catchError((Object _) {}));
    return value;
  }

  @override
  void dispose() {
    final value = state;
    if (value != null) {
      value.dispose();
      unawaited(value.storage.close());
    }
    unawaited(
      NotificationService.instance.rescheduleAll([], [], enabled: false),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<AppState>(
    future: loading,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const _StartupError(
          'The encrypted workspace could not open. Your records have not been erased. Restart and retry.',
        );
      }
      if (!snapshot.hasData) {
        return MaterialApp(
          theme: _theme,
          home: const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          ),
        );
      }
      return ChangeNotifierProvider.value(
        value: snapshot.data!,
        child: const CaseCraftApp(),
      );
    },
  );
}

ThemeData get _theme {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFFC9A66B),
        brightness: Brightness.light,
      ).copyWith(
        primary: const Color(0xFF102033),
        secondary: const Color(0xFFC9A66B),
        surface: Colors.white,
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFFF6F3ED),

    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
    ),
    cardTheme: const CardThemeData(color: Colors.white, elevation: 0),
    navigationBarTheme: const NavigationBarThemeData(
      height: 72,
      backgroundColor: Colors.white,
      indicatorColor: Color(0x1AC9A66B),
    ),
  );
}

class CaseCraftApp extends StatelessWidget {
  const CaseCraftApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'CaseCraft',
    debugShowCheckedModeBanner: false,
    theme: _theme,
    builder: (context, child) =>
        LockGate(child: child ?? const SizedBox.shrink()),
    home: const Shell(),
  );
}

class _StartupError extends StatelessWidget {
  final String message;
  const _StartupError(this.message);
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: _theme,
    home: Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.lock_outline_rounded,
                size: 40,
                color: Color(0xFFB65B5B),
              ),
              const SizedBox(height: 16),
              const Text(
                'CaseCraft could not open its secure storage',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              const Text(
                'Your data has not been changed. Restart the phone and open CaseCraft again. If this keeps happening, contact support with the details below.',
                style: TextStyle(height: 1.4),
              ),
              const SizedBox(height: 16),
              SelectableText(
                message,
                style: const TextStyle(fontSize: 12, color: Color(0xFF6A7280)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

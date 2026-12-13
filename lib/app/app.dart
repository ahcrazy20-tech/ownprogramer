import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../presentation/onboarding/onboarding_screen.dart';
import '../presentation/repos/repo_picker_screen.dart';
import 'providers.dart';
import 'settings.dart';

class RepoPilotApp extends ConsumerWidget {
  const RepoPilotApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    ThemeData theme(Brightness b) => ThemeData(
      useMaterial3: true,
      colorSchemeSeed: const Color(0xFF3B82F6),
      brightness: b,
      cardTheme: const CardThemeData(margin: EdgeInsets.symmetric(vertical: 4)),
    );
    return MaterialApp(
      title: 'RepoPilot',
      debugShowCheckedModeBanner: false,
      locale: Locale(settings.languageCode),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: settings.themeMode,
      home: const _Gate(),
    );
  }
}

class _Gate extends ConsumerStatefulWidget {
  const _Gate();
  @override
  ConsumerState<_Gate> createState() => _GateState();
}

class _GateState extends ConsumerState<_Gate> {
  @override
  void initState() {
    super.initState();
    ref.read(notifierProvider).init();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    return auth.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (_, _) => const OnboardingScreen(),
      data: (token) =>
          token == null ? const OnboardingScreen() : const RepoPickerScreen(),
    );
  }
}

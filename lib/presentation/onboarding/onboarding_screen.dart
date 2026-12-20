import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/l10n.dart';
import '../../app/providers.dart';
import '../../core/errors.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});
  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _gh = TextEditingController();
  final _gemini = TextEditingController();
  final _xai = TextEditingController();
  final _openrouter = TextEditingController();
  final _mistral = TextEditingController();
  final _sambanova = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _gh.dispose();
    _gemini.dispose();
    _xai.dispose();
    _openrouter.dispose();
    _mistral.dispose();
    _sambanova.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final store = ref.read(secureStoreProvider);
    try {
      // Save AI keys first; signing in flips the gate and leaves this screen.
      await store.setAiKey('gemini', _gemini.text);
      await store.setAiKey('xai', _xai.text);
      await store.setAiKey('openrouter', _openrouter.text);
      await store.setAiKey('mistral', _mistral.text);
      await store.setAiKey('sambanova', _sambanova.text);
      await ref.read(authProvider.notifier).signIn(_gh.text);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 12),
            Icon(Icons.rocket_launch_rounded, size: 56, color: scheme.primary),
            const SizedBox(height: 12),
            Text(s.welcome, style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text(s.welcomeSub),
            const SizedBox(height: 24),
            TextField(
              controller: _gh,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: s.githubToken,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.key),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              s.githubTokenHelp,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            TextButton.icon(
              onPressed: () => launchUrl(
                Uri.parse(
                  'https://github.com/settings/personal-access-tokens/new',
                ),
                mode: LaunchMode.externalApplication,
              ),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(s.createToken),
            ),
            const Divider(height: 32),
            Text(s.aiKeys, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(s.aiKeysHelp, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            _keyField(_gemini, s.geminiKey),
            _keyField(_xai, s.xaiKey),
            _keyField(_openrouter, s.openrouterKey),
            _keyField(_mistral, s.mistralKey),
            _keyField(_sambanova, s.sambanovaKey),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!, style: TextStyle(color: scheme.error)),
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 10),
                        Text(s.signingIn),
                      ],
                    )
                  : Text(s.continueBtn),
            ),
          ],
        ),
      ),
    );
  }

  Widget _keyField(TextEditingController c, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      controller: c,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
    ),
  );
}

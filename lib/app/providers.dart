import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../core/errors.dart';
import '../data/github/github_service.dart';
import '../data/llm/gemini_provider.dart';
import '../domain/llm/key_rotation.dart';
import '../data/llm/model_catalog.dart';
import '../data/llm/openai_compatible_provider.dart';
import '../data/notify/keep_alive.dart';
import '../data/notify/notifier.dart';
import '../data/storage/local_stores.dart';
import '../data/storage/repo_index_store.dart';
import '../data/storage/router_store.dart';
import '../data/storage/secure_store.dart';
import '../data/storage/task_stats_store.dart';
import '../data/update/update_service.dart';
import '../domain/entities.dart';
import '../domain/llm/llm_provider.dart';
import '../domain/model_config.dart';
import 'settings.dart';

final secureStoreProvider = Provider<SecureStore>((ref) => SecureStore());
final modelCatalogProvider = Provider<ModelCatalog>((ref) => ModelCatalog());
final keepAliveProvider = Provider<KeepAlive>((ref) => KeepAlive());
final notifierProvider = Provider<AppNotifier>((ref) => AppNotifier());

final notesStoreProvider = Provider<PrefsNotesStore>(
  (ref) => PrefsNotesStore(ref.watch(prefsProvider)),
);
final repoMapStoreProvider = Provider<RepoMapStore>(
  (ref) => RepoMapStore(ref.watch(prefsProvider)),
);
final repoIndexStoreProvider = Provider<RepoIndexStore>(
  (ref) => RepoIndexStore(getTemporaryDirectory),
);
final chatStoreProvider = Provider<ChatStore>(
  (ref) => ChatStore(ref.watch(prefsProvider)),
);
final usageStoreProvider = Provider<UsageStore>(
  (ref) => UsageStore(ref.watch(prefsProvider)),
);
final taskStatsStoreProvider = Provider<TaskStatsStore>(
  (ref) => TaskStatsStore(ref.watch(prefsProvider)),
);
final routerStoreProvider = Provider<RouterStore>(
  (ref) => RouterStore(ref.watch(prefsProvider)),
);
final recentReposProvider = Provider<RecentReposStore>(
  (ref) => RecentReposStore(ref.watch(prefsProvider)),
);

final updateServiceProvider = Provider<UpdateService>((ref) => UpdateService());

final packageInfoProvider = FutureProvider<PackageInfo>(
  (ref) => PackageInfo.fromPlatform(),
);

/// GitHub token state: null = signed out.
class AuthNotifier extends AsyncNotifier<String?> {
  @override
  Future<String?> build() => ref.read(secureStoreProvider).githubToken();

  /// Validates the token against GitHub before storing it. Returns the login.
  Future<String> signIn(String token) async {
    final t = token.trim();
    final login = await GitHubService.withToken(t).currentUserLogin();
    await ref.read(secureStoreProvider).setGithubToken(t);
    state = AsyncData(t);
    return login;
  }

  Future<void> signOut() async {
    await ref.read(secureStoreProvider).setGithubToken(null);
    state = const AsyncData(null);
  }
}

final authProvider = AsyncNotifierProvider<AuthNotifier, String?>(
  AuthNotifier.new,
);

final githubProvider = Provider<GitHubService?>((ref) {
  final token = ref.watch(authProvider).value;
  return token == null ? null : GitHubService.withToken(token);
});

GitHubService requireGitHub(Ref ref) {
  final gh = ref.read(githubProvider);
  if (gh == null) throw GitHubAuthException('Not signed in to GitHub.');
  return gh;
}

final reposProvider = FutureProvider<List<RepoInfo>>((ref) async {
  final gh = ref.watch(githubProvider);
  if (gh == null) return [];
  return gh.listRepos();
});

/// Builds an [LlmProvider] for a model config, or throws when no key is saved.
///
/// When [extraKeyRefs] holds more key slots of the same provider family
/// (`gemini#2`, ...) that have a saved key, the result rotates to the next key
/// on quota or transient server errors before the agent loop falls back to
/// another model.
Future<LlmProvider> buildLlmProvider(
  ModelConfig m,
  SecureStore store, {
  Dio? dio,
  List<String> extraKeyRefs = const [],
}) async {
  final refs = <String>{
    m.keyRef,
    m.keyFamily,
    ...extraKeyRefs.where((r) => r.split('#').first == m.keyFamily),
  };
  final providers = <LlmProvider>[];
  for (final ref in refs) {
    final key = await store.aiKey(ref);
    if (key == null || key.isEmpty) continue;
    providers.add(_buildWithKey(m, key, dio));
  }
  if (providers.isEmpty) {
    throw LlmAuthException(
      'No API key saved for "${m.label}". Add it in Settings.',
    );
  }
  return providers.length == 1
      ? providers.first
      : KeyRotatingProvider(providers);
}

/// A provider that uses exactly [key] (no rotation); used by the key test.
LlmProvider buildSingleKeyProvider(
  ModelConfig m,
  String key, {
  Dio? dio,
  int? maxTokens,
}) => _buildWithKey(m, key, dio, maxTokens: maxTokens);

LlmProvider _buildWithKey(
  ModelConfig m,
  String key,
  Dio? dio, {
  int? maxTokens,
}) {
  switch (m.kind) {
    case ProviderKind.gemini:
      return GeminiProvider(
        apiKey: key,
        model: m.model,
        label: m.label,
        id: m.id,
        dio: dio,
      );
    case ProviderKind.openai:
      if (m.baseUrl.isEmpty || m.model.isEmpty) {
        throw LlmException(
          '"${m.label}" needs a base URL and model name in Settings.',
        );
      }
      return OpenAICompatibleProvider(
        baseUrl: m.baseUrl,
        apiKey: key,
        model: m.model,
        label: m.label,
        id: m.id,
        dio: dio,
        maxOutputTokens: maxTokens,
      );
  }
}

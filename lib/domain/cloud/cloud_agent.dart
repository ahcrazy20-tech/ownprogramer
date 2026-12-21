import 'dart:convert';

import '../model_config.dart';
import 'agent_script.dart';

/// Cloud agent: a workflow + script installed in the target repo that runs
/// the worker loop inside GitHub Actions with a real checkout (build and
/// tests run for real), then pushes an `ai/...` branch for the app to PR.
class CloudAgent {
  static const workflowPath = '.github/workflows/repopilot-agent.yml';
  static const scriptPath = '.github/repopilot/agent.py';
  static const keySecret = 'REPOPILOT_LLM_KEY';

  /// Present in workflows that name each run after its branch and queue per
  /// branch, so several agents can run in parallel (contest / team).
  static const parallelMarker = 'run-name:';

  /// Present in workflows whose agent opens the PR itself (and notifies you).
  static const selfPrMarker = 'open_pr:';
  static String get script => cloudAgentScript;

  static const workflowYaml = r'''name: RepoPilot cloud agent
run-name: RepoPilot cloud agent · ${{ inputs.branch }}
on:
  workflow_dispatch:
    inputs:
      task:
        description: Task for the agent
        required: true
      branch:
        description: Branch to push
        required: true
      model:
        description: Model id
        required: true
      base_url:
        description: OpenAI-compatible base URL
        required: true
      build_cmd:
        description: Build/test command the agent must make pass
        required: false
        default: ''
      open_pr:
        description: Open the PR from inside the run (assigns and notifies you)
        required: false
        default: 'true'
      fallback_models:
        description: Comma-separated fallback model ids on the same provider
        required: false
        default: ''
permissions:
  contents: write
  pull-requests: write
concurrency:
  group: repopilot-agent-${{ inputs.branch || github.ref }}
  cancel-in-progress: false
jobs:
  agent:
    runs-on: ubuntu-latest
    timeout-minutes: 55
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: actions/setup-java@v4
        if: ${{ hashFiles('**/build.gradle', '**/build.gradle.kts') != '' }}
        with:
          distribution: temurin
          java-version: '17'
      - uses: subosito/flutter-action@v2
        if: ${{ hashFiles('pubspec.yaml') != '' }}
        with:
          channel: stable
          cache: true
      - uses: actions/setup-node@v4
        if: ${{ hashFiles('package.json') != '' }}
        with:
          node-version: '20'
      - uses: actions/setup-python@v5
        if: ${{ hashFiles('pyproject.toml', 'requirements.txt') != '' }}
        with:
          python-version: '3.12'
      - uses: actions/setup-go@v5
        if: ${{ hashFiles('go.mod') != '' }}
        with:
          go-version: 'stable'
      - name: Run the agent
        env:
          REPOPILOT_LLM_KEY: ${{ secrets.REPOPILOT_LLM_KEY }}
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
          TASK: ${{ inputs.task }}
          BRANCH: ${{ inputs.branch }}
          LLM_MODEL: ${{ inputs.model }}
          LLM_BASE_URL: ${{ inputs.base_url }}
          BUILD_CMD: ${{ inputs.build_cmd }}
          FALLBACK_MODELS: ${{ inputs.fallback_models }}
          OPEN_PR: ${{ inputs.open_pr }}
        run: python3 .github/repopilot/agent.py
''';

  /// OpenAI-compatible base URL for a configured model (Gemini has one too).
  static String baseUrlFor(ModelConfig m) => m.kind == ProviderKind.gemini
      ? 'https://generativelanguage.googleapis.com/v1beta/openai'
      : m.baseUrl;

  /// The model id sent to the endpoint.
  static String modelFor(ModelConfig m) => m.model;

  /// Build/test command for the repo, guessed from its files (empty = none).
  static String buildCommandFor(Iterable<String> paths) {
    final set = paths.toSet();
    bool has(String f) => set.any((p) => p == f || p.endsWith('/$f'));
    if (set.contains('pubspec.yaml')) {
      return 'flutter pub get && flutter analyze && flutter test';
    }
    if (has('gradlew')) {
      return 'chmod +x ./gradlew && ./gradlew assembleDebug --no-daemon';
    }
    if (set.contains('package.json')) return 'npm ci && npm test --if-present';
    if (set.contains('pyproject.toml') || set.contains('requirements.txt')) {
      return 'pytest';
    }
    if (set.contains('go.mod')) return 'go test ./...';
    if (set.contains('Cargo.toml')) return 'cargo test';
    return '';
  }

  /// Parses the `REPOPILOT_RESULT=` line from the agent's log.
  static Map<String, dynamic>? parseResult(String log) {
    final m = RegExp(r'REPOPILOT_RESULT=(\{.*\})').allMatches(log);
    if (m.isEmpty) return null;
    return _tryJson(m.last.group(1)!);
  }

  static Map<String, dynamic>? _tryJson(String s) {
    try {
      return Map<String, dynamic>.from(jsonDecode(s) as Map);
    } catch (_) {
      return null;
    }
  }
}

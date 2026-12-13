import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pinenacl/x25519.dart';
import 'package:repopilot/data/github/cloud_agent_service.dart';
import 'package:repopilot/domain/cloud/cloud_agent.dart';
import 'package:repopilot/domain/model_config.dart';

void main() {
  test('sealed secret can be opened with the matching private key', () {
    final sk = PrivateKey.generate();
    final sealed = sealSecret(base64.encode(sk.publicKey), 'sk-secret-value');
    final opened = SealedBox(sk).decrypt(
      Uint8List.fromList(base64.decode(sealed)),
    );
    expect(utf8.decode(opened), 'sk-secret-value');
    expect(sealed, isNot(contains('sk-secret')));
  });

  test('embedded agent script equals tool/cloud_agent/agent.py', () {
    expect(CloudAgent.script, File('tool/cloud_agent/agent.py').readAsStringSync());
  });

  test('workflow passes inputs through env, never shell interpolation', () {
    const y = CloudAgent.workflowYaml;
    expect(y, contains('workflow_dispatch'));
    expect(y, contains('secrets.REPOPILOT_LLM_KEY'));
    expect(y, contains('TASK: \${{ inputs.task }}'));
    expect(y, contains('run: python3 .github/repopilot/agent.py'));
    expect(RegExp(r'run:.*\$\{\{ *inputs').hasMatch(y), isFalse);
  });

  test('build command is guessed from repo files', () {
    expect(CloudAgent.buildCommandFor(['pubspec.yaml', 'lib/a.dart']), contains('flutter test'));
    expect(CloudAgent.buildCommandFor(['gradlew', 'app/build.gradle.kts']), contains('assembleDebug'));
    expect(CloudAgent.buildCommandFor(['package.json']), contains('npm'));
    expect(CloudAgent.buildCommandFor(['README.md']), '');
  });

  test('result line is parsed from the log', () {
    const log = 'noise\nREPOPILOT_RESULT={"built": true, "pushed": true, "summary": "x", "changed": ["a.kt"]}\n';
    final r = CloudAgent.parseResult(log)!;
    expect(r['built'], true);
    expect(CloudAgent.parseResult('no result here'), isNull);
  });

  test('gemini models use the OpenAI-compatible endpoint', () {
    final g = ModelConfig.defaults.firstWhere((m) => m.id == 'gemini');
    expect(CloudAgent.baseUrlFor(g), contains('generativelanguage'));
    final o = ModelConfig.defaults.firstWhere((m) => m.id == 'groq');
    expect(CloudAgent.baseUrlFor(o), o.baseUrl);
  });
}

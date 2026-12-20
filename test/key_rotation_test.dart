import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/core/errors.dart';
import 'package:repopilot/domain/chat.dart';
import 'package:repopilot/domain/llm/key_rotation.dart';
import 'package:repopilot/domain/llm/llm_provider.dart';

import 'support/fakes.dart';

Future<List<LlmChunk>> run(LlmProvider p) => p
    .stream(systemPrompt: 's', messages: [ChatMessage.user('x')], tools: const [])
    .toList();

void main() {
  test('rotates to the next key on 429 and keeps the working key', () async {
    final k1 = FakeLlm([quota(), quota()]);
    final k2 = FakeLlm([
      [const TextChunk('a')],
      [const TextChunk('b')],
    ]);
    final p = KeyRotatingProvider([k1, k2]);
    expect((await run(p)).whereType<TextChunk>().single.text, 'a');
    expect(p.currentIndex, 1);
    expect((await run(p)).whereType<TextChunk>().single.text, 'b');
    expect(k1.calls, 1); // second call went straight to key 2
  });

  test('rotates on 503', () async {
    final k1 = FakeLlm([LlmException('503', statusCode: 503)]);
    final k2 = FakeLlm([
      [const TextChunk('ok')],
    ]);
    final out = await run(KeyRotatingProvider([k1, k2]));
    expect(out.whereType<TextChunk>().single.text, 'ok');
  });

  test('does not rotate on auth errors and rethrows after the last key', () async {
    final bad = FakeLlm([LlmAuthException('bad key')]);
    final other = FakeLlm([
      [const TextChunk('x')],
    ]);
    await expectLater(run(KeyRotatingProvider([bad, other])), throwsA(isA<LlmAuthException>()));
    expect(other.calls, 0);

    final q1 = FakeLlm([quota()]);
    final q2 = FakeLlm([quota()]);
    await expectLater(run(KeyRotatingProvider([q1, q2])), throwsA(isA<QuotaException>()));
  });
}

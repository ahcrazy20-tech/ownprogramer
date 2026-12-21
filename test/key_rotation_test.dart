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

  test('does not rotate on auth errors', () async {
    final bad = FakeLlm([LlmAuthException('bad key')]);
    final other = FakeLlm([
      [const TextChunk('x')],
    ]);
    await expectLater(run(KeyRotatingProvider([bad, other])), throwsA(isA<LlmAuthException>()));
    expect(other.calls, 0);
  });

  test('daily limit on every key rethrows so another model can take over', () async {
    final q1 = FakeLlm([QuotaException('d', daily: true)]);
    final q2 = FakeLlm([QuotaException('d', daily: true)]);
    await expectLater(run(KeyRotatingProvider([q1, q2])), throwsA(isA<QuotaException>()));
  });

  test('minute limit: waits for the first key and goes back to it', () async {
    var t = DateTime.utc(2026, 12, 21, 12);
    final k1 = FakeLlm([
      QuotaException('rpm'),
      [const TextChunk('one-again')],
    ]);
    final k2 = FakeLlm([
      QuotaException('rpm'),
    ]);
    final waits = <Duration>[];
    final p = KeyRotatingProvider(
      [k1, k2],
      now: () => t,
      sleep: (d) async {
        waits.add(d);
        t = t.add(d);
      },
    );
    final out = await run(p);
    expect(out.whereType<TextChunk>().single.text, 'one-again');
    expect(waits, isNotEmpty);
    expect(p.currentIndex, 0);
  });

  test('a minute-limited key is used again after the window, first key first', () async {
    var t = DateTime.utc(2026, 12, 21, 12);
    final k1 = FakeLlm([
      QuotaException('rpm'),
      [const TextChunk('k1')],
    ]);
    final k2 = FakeLlm([
      [const TextChunk('k2')],
      [const TextChunk('k2b')],
    ]);
    final p = KeyRotatingProvider([k1, k2], now: () => t);
    expect((await run(p)).whereType<TextChunk>().single.text, 'k2');
    t = t.add(const Duration(seconds: 61));
    expect((await run(p)).whereType<TextChunk>().single.text, 'k1');
  });

  test('an upstream error is not retried on other keys or parked', () async {
    final k1 = FakeLlm([QuotaException('up', upstream: true)]);
    final k2 = FakeLlm([
      [const TextChunk('x')],
    ]);
    await expectLater(run(KeyRotatingProvider([k1, k2])), throwsA(isA<QuotaException>()));
    expect(k2.calls, 0);
  });
}

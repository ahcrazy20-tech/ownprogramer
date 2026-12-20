import 'package:flutter_test/flutter_test.dart';
import 'package:repopilot/domain/agent/approval.dart';
import 'package:repopilot/domain/repomap/project_context.dart';
import 'package:repopilot/domain/routing/router.dart';
import 'package:repopilot/domain/tools/tool_defs.dart';

import 'safe_edits_test.dart' show FileScenario, lines, ready;
import 'tool_executor_test.dart' show call, yes;

void main() {
  group('soft guards: reject once, then let the user decide', () {
    final big = lines(100);
    final args = {
      'files': [
        {'path': 'lib/big.txt', 'content': 'tiny'},
      ],
      'commit_message': 'm',
    };

    test('first overwrite is rejected, the repeat reaches the approval card', () async {
      final (ex, _) = await ready(FileScenario({'lib/big.txt': big}));
      final first = await ex.execute(call(ToolNames.createOrUpdateFiles, args), yes);
      expect(first.isError, isTrue);
      expect(first.content, contains('Rejected'));

      ApprovalRequest? seen;
      final second = await ex.execute(call(ToolNames.createOrUpdateFiles, args), (r) async {
        seen = r;
        return true;
      });
      expect(second.isError, isFalse, reason: second.content);
      expect(seen, isNotNull);
      expect(seen!.guardWarnings, isNotEmpty);
      expect(seen!.riskReasons, contains('guardOverride'));
    });

    test('declining the card keeps the file untouched', () async {
      final (ex, st) = await ready(FileScenario({'lib/big.txt': big}));
      await ex.execute(call(ToolNames.createOrUpdateFiles, args), yes);
      final r = await ex.execute(call(ToolNames.createOrUpdateFiles, args), (_) async => false);
      expect(r.isError, isTrue);
      expect(st.commitsThisTurn, 0);
    });

    test('a new Gradle file with plugin lines commits without any warning', () async {
      final (ex, _) = await ready(FileScenario({}));
      ApprovalRequest? seen;
      final r = await ex.execute(
        call(ToolNames.createOrUpdateFiles, {
          'files': [
            {
              'path': 'android/settings.gradle.kts',
              'content': 'plugins {\n    id("com.android.application") version "8.5.2"\n}\n',
            },
          ],
          'commit_message': 'port',
        }),
        (req) async {
          seen = req;
          return true;
        },
      );
      expect(r.isError, isFalse, reason: r.content);
      expect(seen!.guardWarnings, isEmpty);
    });
  });

  group('ProjectContext', () {
    test('picks docs and manifests, at most five', () {
      final picked = ProjectContext.pick([
        'README.md',
        'CLAUDE.md',
        'AGENTS.md',
        'android/app/build.gradle.kts',
        'android/settings.gradle.kts',
        'pubspec.yaml',
        'package.json',
        'lib/main.dart',
      ]);
      expect(picked.length, lessThanOrEqualTo(5));
      expect(picked.first, 'AGENTS.md');
      expect(picked, contains('pubspec.yaml'));
      expect(picked, isNot(contains('lib/main.dart')));
    });

    test('render cuts long files and respects the total budget', () {
      final out = ProjectContext.render({
        'a.md': 'x' * 4000,
        'b.md': 'short',
      }, perFile: 100, total: 300);
      expect(out, contains('### a.md'));
      expect(out, contains('[cut]'));
      expect(out.length, lessThan(320));
    });

    test('nothing to pick gives an empty context', () {
      expect(ProjectContext.pick(['lib/a.dart']), isEmpty);
      expect(ProjectContext.render({}), '');
    });
  });

  test('porting or building a new app is classified as a hard task', () {
    expect(TaskClassifier.classify('اعمل نسخة اندرويد من اللعبة واكتب الكود'), TaskTier.hard);
    expect(TaskClassifier.classify('port the iOS app to Android and add the build'), TaskTier.hard);
    expect(TaskClassifier.classify('fix the typo in README'), TaskTier.standard);
  });
}

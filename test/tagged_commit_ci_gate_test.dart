import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group(
    'tagged commit CI verification',
    () {
      late Directory commands;
      late String verify;

      setUp(() async {
        final workflow = loadYaml(
          File('.github/workflows/release.yml').readAsStringSync(),
        );
        verify = workflow['jobs']['verify-ci']['steps'].single['run'] as String;
        commands = await Directory.systemTemp.createTemp('levit-ci-gate-');
        addTearDown(() => commands.delete(recursive: true));
        Future<void> stub(String name, String script) async {
          final file = File('${commands.path}/$name');
          await file.writeAsString('#!/bin/sh\n$script\n');
          await Process.run('chmod', ['+x', file.path]);
        }

        // The gate can be in an earlier attempt when only tagging was retried.
        await stub('gh', r'''
if [ -n "$FAIL_ONCE" ] && [ ! -f "$FAIL_ONCE" ]; then
  touch "$FAIL_ONCE"
  exit 1
fi
case "$*" in
  *"/workflows/main_push.yml/runs"*"branch=main"*"event=push"*"head_sha=$GITHUB_SHA"*) echo "$RUNS" ;;
  *"/runs/42/jobs?filter=all&per_page=100"*) echo "$JOBS" ;;
  *) exit 2 ;;
esac
exit "$API_STATUS"
''');
        await stub('sleep', 'exit 0');
      });

      Future<int> verifyCommit({
        String repo = 'org/repo',
        String sha = 'tested',
        String jobSha = 'tested',
        String gate = 'Main CI gate',
        String conclusion = 'success',
        String status = 'completed',
        int apiStatus = 0,
        bool transientApiError = false,
      }) async {
        final marker = '${commands.path}/failed_once';
        final result = await Process.run(
          'bash',
          ['-eo', 'pipefail', '-c', verify],
          environment: {
            'PATH': '${commands.path}:${Platform.environment['PATH']}',
            'GITHUB_REPOSITORY': 'org/repo',
            'GITHUB_SHA': 'tested',
            'API_STATUS': '$apiStatus',
            if (transientApiError) 'FAIL_ONCE': marker,
            'RUNS': jsonEncode({
              'workflow_runs': [
                {
                  'id': 42,
                  'head_sha': sha,
                  'event': 'push',
                  'head_branch': 'main',
                  'head_repository': {'full_name': repo},
                  'status': 'in_progress',
                },
              ],
            }),
            'JOBS': jsonEncode({
              'jobs': [
                {
                  'name': gate,
                  'head_sha': jobSha,
                  'status': status,
                  'conclusion': conclusion,
                },
              ],
            }),
          },
        );
        return result.exitCode;
      }

      test(
        'a completed main gate qualifies while the tagger is running',
        () async {
          expect(await verifyCommit(), 0);
        },
      );

      test('a transient GitHub API error retries before failing', () async {
        expect(await verifyCommit(transientApiError: true), 0);
      });

      test(
        'only a successful main gate for the matching repository and commit qualifies',
        () async {
          expect(await verifyCommit(repo: 'fork/repo'), isNot(0));
          expect(await verifyCommit(sha: 'different'), isNot(0));
          expect(await verifyCommit(jobSha: 'different'), isNot(0));
          expect(await verifyCommit(gate: 'Main PR gate'), isNot(0));
          expect(await verifyCommit(conclusion: 'failure'), isNot(0));
          expect(await verifyCommit(status: 'in_progress'), isNot(0));
          expect(await verifyCommit(apiStatus: 1), isNot(0));
        },
      );
    },
    skip: Platform.isWindows ? 'Exercises the Bash workflow step.' : false,
  );
}

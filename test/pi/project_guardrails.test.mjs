import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import test from 'node:test';
import guardrails from '../../.pi/extensions/project-guardrails.ts';

async function harness(t) {
  const cwd = await mkdtemp(join(tmpdir(), 'rails-guardrails-'));
  t.after(() => rm(cwd, { recursive: true, force: true }));
  const git = (...args) => execFileSync('git', args, { cwd, encoding: 'utf8' });
  const write = async (path, contents = '# changed\n') => {
    const destination = join(cwd, path);
    await mkdir(dirname(destination), { recursive: true });
    await writeFile(destination, contents);
  };
  git('init', '-q');
  await write('config/application.rb', '# original\n');
  await write('app/models/user.rb', '# original\n');
  await write('test/models/user_test.rb', '# original\n');
  git('add', '.');
  git('-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'initial');

  const handlers = new Map();
  const commands = [];
  const failing = new Set();
  guardrails({
    on: (event, handler) => handlers.set(event, handler),
    exec: async (file, args) => {
      if (file === 'git') return { code: 0, stdout: git(...args), stderr: '' };
      commands.push([file, ...args]);
      return { code: Number(failing.has(file)), stdout: '', stderr: '검사 출력' };
    },
  });
  const ctx = { cwd, hasUI: false };
  return {
    commands, failing, git, write,
    start: () => handlers.get('before_agent_start')({}, ctx),
    edit: (path) => handlers.get('tool_result')({ toolName: 'edit', input: { path }, content: [] }, ctx),
    settle: (entries = []) => handlers.get('agent_before_settle')({ entries }, ctx),
    end: (aborted = false) => handlers.get('agent_settled')({ aborted }, ctx),
  };
}

test('읽기 전용 요청은 기존 작업 파일을 검사하지 않는다', async (t) => {
  const h = await harness(t);
  await h.write('app/models/user.rb');
  await h.start();
  await h.settle();
  assert.deepEqual(h.commands, []);
});

test('수정 직후 lint는 기존 도구 결과를 남기고 완료 시 중복 실행하지 않는다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('app/models/user.rb');
  await h.edit('app/models/user.rb');
  assert.deepEqual(h.commands, [['bin/rubocop', '--', 'app/models/user.rb']]);
  await h.settle();
  assert.equal(h.commands.filter(([file]) => file === 'bin/rubocop').length, 1);
  assert.ok(h.commands.some((cmd) => cmd.includes('bin/packwerk') && cmd.includes('check')));
  assert.ok(h.commands.some((cmd) => cmd.includes('rspec')));
  assert.ok(h.commands.some((cmd) => cmd.includes('bin/rails') && cmd.includes('test')));
  assert.deepEqual(h.commands.at(-1), ['env', 'RAILS_ENV=test', 'bin/rake', 'quality']);
});

test('수정 직후 린트가 실패하면 편집은 성공으로 남기고 검사 결과를 덧붙인다', async (t) => {
  const h = await harness(t);
  h.failing.add('bin/rubocop');
  await h.start();
  await h.write('app/models/user.rb');
  const result = await h.edit('app/models/user.rb');
  assert.equal(result.isError, undefined);
  assert.match(result.content.at(-1).text, /RuboCop/);
  assert.equal((await h.settle()).continue, true);
});

test('셸에서 수정하고 커밋까지 한 변경도 종료 검사에 포함한다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('app/models/user.rb');
  h.git('add', '.');
  h.git('-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'shell change');
  await h.settle();
  assert.ok(h.commands.some(([file, , path]) => file === 'bin/rubocop' && path === 'app/models/user.rb'));
});

test('기존 변경 파일을 다시 수정하면 감지하고, 테스트만 바꾸면 해당 테스트를 선택한다', async (t) => {
  const h = await harness(t);
  await h.write('test/models/user_test.rb', '# existing\n');
  await h.write('coverage/.quality_last_run.json', '{}');
  h.git('add', '-f', 'coverage/.quality_last_run.json');
  await h.start();
  await h.write('test/models/user_test.rb', '# new\n');
  await h.settle();
  assert.ok(h.commands.some((cmd) => cmd.includes('bin/rails') && cmd.includes('test/models/user_test.rb')));
  assert.ok(!h.commands.some((cmd) => cmd.includes('rspec')));
});

test('시스템 테스트만 수정하면 해당 파일을 명시해서 실행한다', async (t) => {
  const h = await harness(t);
  await h.write('coverage/.quality_last_run.json', '{}');
  h.git('add', '-f', 'coverage/.quality_last_run.json');
  await h.start();
  await h.write('test/system/articles_test.rb');
  await h.settle();
  assert.ok(h.commands.some((cmd) => cmd.includes('test') && cmd.includes('test/system/articles_test.rb')));
  assert.ok(!h.commands.some((cmd) => cmd.includes('rspec')));
});

test('Packwerk 설정 변경은 validate·check·layer probe를 실행한다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('app/models/package.yml');
  await h.settle();
  assert.ok(h.commands.some((cmd) => cmd.includes('bin/packwerk') && cmd.includes('validate')));
  assert.ok(h.commands.some((cmd) => cmd.includes('bin/packwerk') && cmd.includes('check')));
  assert.ok(h.commands.some((cmd) => cmd.includes('bin/packwerk-layer-probe')));
});

test('필수 검사 실패는 기존 항목을 보존하고 한 번만 수정 기회를 요청한다', async (t) => {
  const h = await harness(t);
  const previous = { type: 'custom', customType: 'other' };
  await h.start();
  await h.write('app/models/user.rb');
  h.failing.add('env');
  const first = await h.settle([previous]);
  assert.equal(first.continue, true);
  assert.equal(first.entries[0], previous);
  assert.match(first.entries[1].content, /Packwerk/);
  const second = await h.settle();
  assert.notEqual(second.continue, true);
  assert.match(second.entries[0].content, /검증 실패/);
  h.end();
  h.failing.clear();
  await h.start();
  await h.settle();
  const before = h.commands.length;
  h.end();
  await h.start();
  await h.settle();
  assert.equal(h.commands.length, before);
});

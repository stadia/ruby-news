import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdir, mkdtemp, realpath, rm, symlink, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import test from 'node:test';
import guardrails from '../../.pi/extensions/project-guardrails.ts';

async function harness(t) {
  const cwd = await realpath(await mkdtemp(join(tmpdir(), 'rails-guardrails-')));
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
  const overrides = new Map();
  const notices = [];
  const signal = new AbortController();
  guardrails({
    on: (event, handler) => handlers.set(event, handler),
    exec: async (file, args, options) => {
      assert.equal(options.cwd, cwd);
      assert.equal(options.signal, signal.signal);
      assert.ok(options.timeout > 0);
      const key = [file, ...args].join(' ');
      const failure = failing.has(key) || failing.has(file);
      if (file !== 'git') commands.push([file, ...args]);
      if (overrides.has(key)) return overrides.get(key)();
      if (file === 'git' && !failure) return { code: 0, stdout: git(...args), stderr: '' };
      return { code: failure ? 1 : 0, stdout: '', stderr: '검사 출력' };
    },
  });
  const ctx = { cwd, signal: signal.signal, hasUI: true, ui: { notify: (...args) => notices.push(args), setStatus() {} } };
  return {
    commands, failing, git, write, notices, signal, overrides, cwd,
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

test('즉시 검사와 종료 검사 모두 RuboCop의 제외 설정을 지킨다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('app/models/user.rb');
  await h.edit('app/models/user.rb');
  const lint = ['bin/rubocop', '--force-exclusion', '--', 'app/models/user.rb'];
  assert.deepEqual(h.commands, [lint]);
  await h.settle();
  assert.deepEqual(h.commands, [lint, lint, ...fullRailsChecks]);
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
  assert.deepEqual(h.commands, [['bin/rubocop', '--force-exclusion', '--', 'app/models/user.rb'], ...fullRailsChecks]);
});

test('이미 수정된 테스트를 다시 바꾸면 오래된 스냅샷이 있어도 전체 테스트로 갱신한다', async (t) => {
  const h = await harness(t);
  await h.write('test/models/user_test.rb', '# existing\n');
  await h.write('coverage/.quality_last_run.json', '{}');
  await h.start();
  await h.write('test/models/user_test.rb', '# new\n');
  await h.settle();
  assert.deepEqual(h.commands, [['bin/rubocop', '--force-exclusion', '--', 'test/models/user_test.rb'], ...fullRailsChecks]);
});

test('시스템 테스트만 수정하면 해당 파일을 명시해서 실행한다', async (t) => {
  const h = await harness(t);
  await h.write('coverage/.quality_last_run.json', '{}');
  await h.start();
  await h.write('test/system/articles_test.rb');
  await h.settle();
  assert.deepEqual(h.commands, [
    ['bin/rubocop', '--force-exclusion', '--', 'test/system/articles_test.rb'],
    ...fullRailsChecks.slice(0, -1),
    ['env', 'RAILS_ENV=test', 'bin/rails', 'test', 'test/system/articles_test.rb'],
    fullRailsChecks.at(-1),
  ]);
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

const fullRailsChecks = [
  ['env', 'RAILS_ENV=test', 'bin/packwerk', 'check'],
  ['env', 'RAILS_ENV=test', 'bin/rails', 'tailwindcss:build'],
  ['env', 'RAILS_ENV=test', 'bundle', 'exec', 'rspec'],
  ['env', 'RAILS_ENV=test', 'bin/rails', 'test'],
  ['env', 'RAILS_ENV=test', 'bin/rake', 'quality'],
];

test('필수 검사 실패는 기존 항목을 보존하고 한 번만 수정 기회를 요청한다', async (t) => {
  const h = await harness(t);
  const previous = { type: 'custom', customType: 'other' };
  await h.start();
  await h.write('app/models/user.rb');
  h.failing.add('env RAILS_ENV=test bin/packwerk check');
  const first = await h.settle([previous]);
  assert.equal(first.continue, true);
  assert.equal(first.entries[0], previous);
  assert.match(first.entries[1].content, /Packwerk/);
  const second = await h.settle();
  assert.notEqual(second.continue, true);
  assert.match(second.entries[0].content, /검증 실패/);
  assert.ok(h.notices.some(([message, level]) => level === 'error' && message.includes('Packwerk')));
  h.end();
  const before = h.commands.length;
  await h.start();
  assert.equal(await h.settle(), undefined);
  assert.equal(h.commands.length, before);
  await h.write('app/models/user.rb', '# changed again\n');
  assert.equal((await h.settle()).continue, true);
});

test('같은 run에서 검사를 통과한 뒤 바뀐 파일도 다음 종료 경계에서 확인한다', async (t) => {
  const h = await harness(t);
  await h.start();
  assert.equal(await h.settle(), undefined);
  await h.write('app/models/user.rb');
  await h.settle();
  await h.write('app/models/user.rb', '# queued work\n');
  await h.settle();
  assert.equal(h.commands.filter((cmd) => cmd.includes('quality')).length, 2);
});

test('.simplecov만 바꿔도 종료 검사에서 전체 테스트를 실행한다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('.simplecov');
  await h.settle();
  assert.deepEqual(h.commands, fullRailsChecks);
});

test('RuboCop 설정을 원복해도 종료 직전에는 현재 설정으로 검사한다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('.rubocop.yml');
  await h.write('app/models/user.rb');
  await h.edit('app/models/user.rb');
  h.git('clean', '-f', '--', '.rubocop.yml');
  h.failing.add('bin/rubocop');
  assert.equal((await h.settle()).continue, true);
  assert.equal(h.commands.length, 2);
});

test('시작 시 Git 검사가 실패하면 사용자에게 원인을 알리고 자동 재시도하지 않는다', async (t) => {
  const h = await harness(t);
  h.failing.add('git');
  await h.start();
  const result = await h.settle();
  assert.notEqual(result.continue, true);
  assert.match(h.notices.at(-1)[0], /git rev-parse/);
  assert.equal(h.notices.at(-1)[1], 'error');
});

test('설정 또는 락 파일 변경은 전체 RuboCop을 실행한다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('.rubocop.yml');
  await h.settle();
  await h.write('Gemfile.lock');
  await h.settle();
  assert.deepEqual(h.commands, [['bin/rubocop'], ...fullRailsChecks, ['bin/rubocop'], ...fullRailsChecks]);
});

test('검사 도중 바뀐 파일을 통과 처리하지 않는다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('app/models/user.rb');
  h.overrides.set('env RAILS_ENV=test bin/rake quality', async () => {
    await h.write('app/models/user.rb', '# during checks\n');
    return { code: 0, stdout: '', stderr: '' };
  });
  const result = await h.settle();
  assert.equal(result.continue, true);
  assert.match(result.entries[0].content, /검사 도중/);
});

test('출력 한도 초과와 DB 연결 실패는 자동 수정 요청 없이 보고한다', async (t) => {
  const h = await harness(t);
  const command = 'env RAILS_ENV=test bin/packwerk check';
  await h.start();
  await h.write('.simplecov');
  h.overrides.set(command, () => ({ code: 0, stdout: '', stderr: '', killed: true, truncated: true }));
  assert.notEqual((await h.settle()).continue, true);
  assert.match(h.notices.at(-1)[0], /출력 한도 초과/);
  h.overrides.set(command, () => ({ code: 1, stdout: '', stderr: 'ActiveRecord::ConnectionNotEstablished' }));
  assert.notEqual((await h.settle()).continue, true);
  assert.match(h.notices.at(-1)[0], /ConnectionNotEstablished/);
});

test('중단한 작업에 자동 수정 요청을 보내지 않고 미검증을 표시한다', async (t) => {
  const h = await harness(t);
  await h.start();
  await h.write('.simplecov');
  h.failing.add('env RAILS_ENV=test bin/packwerk check');
  h.signal.abort();
  assert.equal(await h.settle(), undefined);
  h.end(true);
  assert.equal(h.notices.at(-1)[1], 'warning');
});

test('레포 밖 Ruby 파일과 심볼릭 링크는 린트하지 않는다', async (t) => {
  const h = await harness(t);
  const outside = await mkdtemp(join(tmpdir(), 'rails-guardrails-outside-'));
  t.after(() => rm(outside, { recursive: true, force: true }));
  const external = join(outside, 'example.rb');
  await writeFile(external, '# outside\n');
  await symlink(external, join(h.cwd, 'app/models/alias.rb'));
  await h.start();
  assert.match((await h.edit(external)).content.at(-1).text, /검사 범위 밖/);
  assert.match((await h.edit('app/models/alias.rb')).content.at(-1).text, /검사 범위 밖/);
  await h.edit('@app/models/user.rb');
  assert.deepEqual(h.commands, [['bin/rubocop', '--force-exclusion', '--', 'app/models/user.rb']]);
});

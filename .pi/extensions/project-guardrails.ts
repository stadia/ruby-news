import type { ExtensionAPI, ExtensionContext } from '@earendil-works/pi-coding-agent';
import { createHash } from 'node:crypto';
import { lstat, readFile, readlink, realpath } from 'node:fs/promises';
import { homedir } from 'node:os';
import { isAbsolute, join, relative, resolve, sep } from 'node:path';

const minute = 60_000;
const statusKey = 'al-news-guardrails';
const rubyFile = /(?:\.(?:rb|rake|gemspec|jbuilder)$|^(?:Gemfile|Rakefile|config\.ru)$)/;
const lintConfig = /(?:^|\/)\.rubocop(?:[._-][^/]+)?\.ya?ml$/;
const packageConfig = /(?:^|\/)(?:package(?:_todo)?|packwerk)\.yml$/;
const railsPath = /^(?:(?:app|lib|config|db|spec|test)\/|Gemfile(?:\.lock)?$|Rakefile$|config\.ru$|\.ruby-version$|\.rspec$|\.simplecov$|bin\/(?:rails|rake|packwerk(?:-layer-probe)?|rubocop)$)/;
const systemTest = /^test\/system\/.*_test\.rb$/;

type Snapshot = Map<string, string>;
type Step = { name: string; command: string; args: string[]; timeout: number };
type Work = { root: string; head: string; baseline: Snapshot };
type Failure = { message: string; retryable: boolean };
type CommandResult = { code: number; stdout: string; stderr: string; killed?: boolean; truncated?: boolean };

function isRelevant(path: string) {
  return railsPath.test(path) || rubyFile.test(path) || lintConfig.test(path) || packageConfig.test(path);
}

function isMissing(error: unknown) {
  return (error as NodeJS.ErrnoException).code === 'ENOENT' || (error as NodeJS.ErrnoException).code === 'ENOTDIR';
}

async function fingerprint(path: string): Promise<string> {
  try {
    const stat = await lstat(path);
    if (stat.isSymbolicLink()) return `link:${await readlink(path)}`;
    if (!stat.isFile()) return 'not-a-file';
    return `file:${stat.mode}:${createHash('sha256').update(await readFile(path)).digest('hex')}`;
  } catch (error) {
    if (isMissing(error)) return 'deleted';
    throw error;
  }
}

function changesSince(before: Snapshot, after: Snapshot) {
  return [...new Set([...before.keys(), ...after.keys()])].filter((path) => before.get(path) !== after.get(path)).sort();
}

function railsStep(name: string, args: string[], timeout = 8 * minute): Step {
  return { name, command: 'env', args: ['RAILS_ENV=test', ...args], timeout };
}

function lintStep(paths: string[]): Step {
  return { name: 'RuboCop', command: 'bin/rubocop', args: paths.length ? ['--force-exclusion', '--', ...paths] : [], timeout: 2 * minute };
}

function testSteps(paths: string[], snapshot: Snapshot) {
  // 부분 실행은 품질 게이트가 읽는 coverage/.quality_last_run.json을 갱신하지 않는다.
  const steps = [
    railsStep('Tailwind CSS', ['bin/rails', 'tailwindcss:build'], 2 * minute),
    railsStep('RSpec', ['bundle', 'exec', 'rspec']),
    railsStep('Minitest', ['bin/rails', 'test']),
  ];
  const system = paths.filter((path) => systemTest.test(path) && snapshot.get(path)?.startsWith('file:'));
  // test:system은 경로를 넘겨도 test/system 전체를 포함하므로 명시 경로는 test에 전달한다.
  if (system.length) steps.push(railsStep('Rails 시스템 테스트', ['bin/rails', 'test', ...system]));
  steps.push(railsStep('품질 게이트', ['bin/rake', 'quality'], 2 * minute));
  return steps;
}

function succeeded(result: CommandResult) {
  return result.code === 0 && !result.killed && !result.truncated;
}

function commandFailure(name: string, result: CommandResult, timeout: number): Failure {
  const reason = result.truncated ? '출력 한도 초과' : result.killed ? `중단 또는 시간 초과(제한 ${timeout / 1000}초)` : `종료 코드 ${result.code}`;
  const output = [result.stdout.trim().slice(-2500), result.stderr.trim().slice(-1500)].filter(Boolean).join('\n');
  const unavailable = /(?:PG::ConnectionBad|ActiveRecord::ConnectionNotEstablished|ActiveRecord::NoDatabaseError|Bundler::GemNotFound)/i.test(result.stdout + result.stderr);
  return {
    message: `${name} (${reason})${output ? `\n${output}` : ''}`,
    retryable: !result.killed && !result.truncated && ![126, 127].includes(result.code) && !unavailable,
  };
}

function notify(ctx: ExtensionContext, message: string, level: 'info' | 'warning' | 'error') {
  if (ctx.hasUI) {
    try {
      ctx.ui.notify(message, level);
      return;
    } catch {
      // UI 실패가 검사 결과를 바꾸지 않게 stderr로 전달한다.
    }
  }
  if (level !== 'info') process.stderr.write(`${message}\n`);
}

function setStatus(ctx: ExtensionContext, status?: string) {
  if (!ctx.hasUI) return;
  try { ctx.ui.setStatus(statusKey, status); } catch { /* 상태 표시는 검사 판정과 별개다. */ }
}

export default function projectGuardrails(pi: ExtensionAPI) {
  let work: Work | undefined;
  let startError: string | undefined;
  let retried = false;

  async function git(ctx: ExtensionContext, cwd: string, args: string[]) {
    const timeout = 10_000;
    const result = await pi.exec('git', args, { cwd, signal: ctx.signal, timeout, maxBuffer: 4 * 1024 * 1024 });
    if (!succeeded(result)) throw new Error(commandFailure(`git ${args[0]}`, result, timeout).message);
    return result.stdout;
  }

  async function snapshot(ctx: ExtensionContext, root: string, head: string) {
    const tracked = await git(ctx, root, ['diff', '--name-only', '--no-renames', '-z', head, '--']);
    const untracked = await git(ctx, root, ['ls-files', '--others', '--exclude-standard', '-z']);
    const paths = [...new Set((tracked + untracked).split('\0').filter(isRelevant))];
    const result: Snapshot = new Map();
    for (const path of paths) result.set(path, await fingerprint(join(root, path)));
    return result;
  }

  async function run(ctx: ExtensionContext, root: string, step: Step) {
    setStatus(ctx, `가드레일: ${step.name}`);
    try {
      const result = await pi.exec(step.command, step.args, {
        cwd: root, signal: ctx.signal, timeout: step.timeout, maxBuffer: 8 * 1024 * 1024,
      });
      if (!succeeded(result)) return commandFailure(step.name, result, step.timeout);
    } finally {
      setStatus(ctx);
    }
  }

  pi.on('before_agent_start', async (_event, ctx) => {
    if (work) return;
    try {
      const root = await realpath((await git(ctx, ctx.cwd, ['rev-parse', '--show-toplevel'])).replace(/\n$/, ''));
      const head = (await git(ctx, root, ['rev-parse', 'HEAD'])).trim();
      work = { root, head, baseline: await snapshot(ctx, root, head) };
      startError = undefined;
    } catch (error) {
      startError = String(error);
    }
  });

  pi.on('tool_result', async (event, ctx) => {
    if (!work || event.isError || !['write', 'edit'].includes(event.toolName) || typeof event.input.path !== 'string') return;
    try {
      const raw = event.input.path.replace(/^@/, '');
      const input = resolve(ctx.cwd, raw.startsWith('~/') ? join(homedir(), raw.slice(2)) : raw);
      const requested = relative(work.root, input);
      if (!rubyFile.test(raw) && !rubyFile.test(requested) && !requested.startsWith('sorbet/')) return;
      const stat = await lstat(input);
      const path = relative(work.root, await realpath(input));
      if (!stat.isFile() || path === '..' || path.startsWith(`..${sep}`) || isAbsolute(path) || path.startsWith('sorbet/')) {
        const text = `가드레일 검사 범위 밖 파일: ${raw}`;
        return { content: [...event.content, { type: 'text', text }] };
      }
      if (!rubyFile.test(path)) return;
      const failure = await run(ctx, work.root, lintStep([path]));
      if (failure) return { content: [...event.content, { type: 'text', text: `파일 수정은 적용됐지만 가드레일 검사에 실패했습니다.\n${failure.message}` }] };
    } catch (error) {
      return { content: [...event.content, { type: 'text', text: `파일 수정은 적용됐지만 RuboCop을 실행하지 못했습니다.\n${String(error)}` }] };
    }
  });

  pi.on('agent_before_settle', async (event, ctx) => {
    if (ctx.signal?.aborted) return;
    let failure: Failure | undefined = startError ? { message: `검증을 시작하지 못했습니다.\n${startError}`, retryable: false } : undefined;
    if (work) {
      try {
        const current = await snapshot(ctx, work.root, work.head);
        const paths = changesSince(work.baseline, current);
        if (!paths.length) return;
        const steps: Step[] = [];
        const allLint = paths.some((path) => lintConfig.test(path) || path === 'bin/rubocop' || path === 'Gemfile.lock');
        // 즉시 lint를 통과했어도 그 사이 설정이 바뀌었을 수 있다.
        const ruby = paths.filter((path) => rubyFile.test(path) && current.get(path)?.startsWith('file:'));
        if (allLint || ruby.length) steps.push(lintStep(allLint ? [] : ruby));
        const configChanged = paths.some((path) => packageConfig.test(path) || path === 'bin/packwerk-layer-probe');
        if (configChanged) steps.push(railsStep('Packwerk 설정', ['bin/packwerk', 'validate']));
        steps.push(railsStep('Packwerk 계층 경계', ['bin/packwerk', 'check']));
        if (configChanged) steps.push(railsStep('Packwerk 계층 probe', ['bin/packwerk-layer-probe']));
        steps.push(...testSteps(paths, current));
        for (const step of steps) {
          if (ctx.signal?.aborted) return;
          failure = await run(ctx, work.root, step);
          if (failure) break;
        }
        if (!failure && changesSince(current, await snapshot(ctx, work.root, work.head)).length) {
          failure = { message: '검사 도중 Rails 관련 파일이 다시 바뀌어 다시 검사해야 합니다.', retryable: true };
        }
        if (!failure) {
          work.baseline = current;
          notify(ctx, 'Rails 가드레일 검사 통과', 'info');
          return;
        }
      } catch (error) {
        failure = { message: String(error), retryable: false };
      }
    }
    if (!failure || ctx.signal?.aborted) return;
    const retry = !retried && failure.retryable;
    if (retry) retried = true;
    const heading = retry ? '검증 실패: 수정 후 다시 검사하세요.' : '검증 실패: 작업이 검증되지 않았습니다.';
    const content = `${heading}\n${failure.message}`;
    if (!retry) notify(ctx, content, 'error');
    return {
      entries: [...event.entries, { type: 'custom_message' as const, customType: statusKey, content, display: true }],
      ...(retry ? { continue: true } : {}),
    };
  });

  pi.on('agent_settled', (event, ctx) => {
    if (event.aborted && (work || startError)) notify(ctx, '작업이 중단되어 Rails 변경의 검증이 끝나지 않았을 수 있습니다.', 'warning');
    work = undefined;
    startError = undefined;
    retried = false;
    setStatus(ctx);
  });
}

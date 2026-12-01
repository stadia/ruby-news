import type { ExtensionAPI, ExtensionContext } from '@earendil-works/pi-coding-agent';
import { createHash } from 'node:crypto';
import { access, lstat, readFile, readlink, realpath } from 'node:fs/promises';
import { isAbsolute, join, relative, resolve, sep } from 'node:path';

const minute = 60_000;
const statusKey = 'al-news-guardrails';
const rubyFile = /(?:\.(?:rb|rake|gemspec|jbuilder)$|^(?:Gemfile|Rakefile|config\.ru)$)/;
const lintConfig = /(?:^|\/)\.rubocop(?:[._-][^/]+)?\.ya?ml$/;
const packageConfig = /(?:^|\/)(?:package(?:_todo)?|packwerk)\.yml$/;
const railsPath = /^(?:(?:app|lib|config|db|spec|test)\/|Gemfile(?:\.lock)?$|Rakefile$|config\.ru$|\.ruby-version$|\.rspec$|bin\/(?:rails|rake|packwerk(?:-layer-probe)?|rubocop)$)/;
const minitest = /^test\/(?!system\/|fixtures\/|support\/).*_test\.rb$/;
const systemTest = /^test\/system\/.*_test\.rb$/;
const rspec = /^spec\/(?!fixtures\/|support\/).*_spec\.rb$/;

type Snapshot = Map<string, string>;
type Step = { name: string; command: string; args: string[]; timeout: number };
type Work = { root: string; head: string; baseline: Snapshot; linted: Snapshot };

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
  return { name: 'RuboCop', command: 'bin/rubocop', args: paths.length ? ['--', ...paths] : [], timeout: 2 * minute };
}

async function testSteps(root: string, paths: string[], snapshot: Snapshot) {
  // 실행 파일만 바뀌면 그 파일을 실행한다. 앱·fixture·설정은 영향 범위를 단정하지 않는다.
  const onlyTests = paths.every((path) => (minitest.test(path) || rspec.test(path) || systemTest.test(path)) && snapshot.get(path)?.startsWith('file:'));
  const hasCoverage = await access(join(root, 'coverage/.quality_last_run.json')).then(() => true, (error: unknown) => {
    if (isMissing(error)) return false;
    throw error;
  });
  const full = !onlyTests || !hasCoverage;
  const specs = paths.filter((path) => rspec.test(path));
  const tests = paths.filter((path) => minitest.test(path));
  const steps = [railsStep('Tailwind CSS', ['bin/rails', 'tailwindcss:build'], 2 * minute)];
  if (full || specs.length) steps.push(railsStep('RSpec', ['bundle', 'exec', 'rspec', ...(full ? [] : ['--', ...specs])]));
  if (full || tests.length) steps.push(railsStep('Minitest', ['bin/rails', 'test', ...(full ? [] : tests)]));
  const system = paths.filter((path) => systemTest.test(path) && snapshot.get(path)?.startsWith('file:'));
  // test:system은 경로를 넘겨도 test/system 전체를 포함하므로 명시 경로는 test에 전달한다.
  if (system.length) steps.push(railsStep('Rails 시스템 테스트', ['bin/rails', 'test', ...system]));
  steps.push(railsStep('품질 게이트', ['bin/rake', 'quality'], 2 * minute));
  return steps;
}

export default function projectGuardrails(pi: ExtensionAPI) {
  let work: Work | undefined;
  let startError: string | undefined;
  let retried = false;

  async function git(ctx: ExtensionContext, cwd: string, args: string[]) {
    const result = await pi.exec('git', args, { cwd, signal: ctx.signal, timeout: 10_000, maxBuffer: 4 * 1024 * 1024 });
    if (result.code !== 0) throw new Error(`git ${args[0]}: ${result.stderr.trim().slice(-1500) || `종료 코드 ${result.code}`}`);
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
    if (ctx.hasUI) ctx.ui.setStatus(statusKey, `가드레일: ${step.name}`);
    try {
      const result = await pi.exec(step.command, step.args, {
        cwd: root, signal: ctx.signal, timeout: step.timeout, maxBuffer: 8 * 1024 * 1024,
      });
      if (result.code === 0) return;
      const reason = result.truncated ? '출력 한도 초과' : result.killed ? '중단 또는 시간 초과' : `종료 코드 ${result.code}`;
      const output = [result.stdout.trim().slice(-2500), result.stderr.trim().slice(-1500)].filter(Boolean).join('\n');
      return `${step.name} (${reason})${output ? `\n${output}` : ''}`;
    } finally {
      if (ctx.hasUI) ctx.ui.setStatus(statusKey, undefined);
    }
  }

  pi.on('before_agent_start', async (_event, ctx) => {
    if (work) return;
    try {
      const root = await realpath((await git(ctx, ctx.cwd, ['rev-parse', '--show-toplevel'])).replace(/\n$/, ''));
      const head = (await git(ctx, root, ['rev-parse', 'HEAD'])).trim();
      work = { root, head, baseline: await snapshot(ctx, root, head), linted: new Map() };
      startError = undefined;
    } catch (error) {
      startError = String(error);
    }
  });

  pi.on('tool_result', async (event, ctx) => {
    if (!work || event.isError || !['write', 'edit'].includes(event.toolName) || typeof event.input.path !== 'string') return;
    try {
      const input = resolve(ctx.cwd, event.input.path);
      if (!rubyFile.test(event.input.path) && !rubyFile.test(relative(ctx.cwd, input))) return;
      if (!(await lstat(input)).isFile()) return;
      const absolute = await realpath(input);
      const path = relative(work.root, absolute);
      if (!path || path === '..' || path.startsWith(`..${sep}`) || isAbsolute(path) || !rubyFile.test(path)) return;
      const before = await fingerprint(absolute);
      if (!before.startsWith('file:')) return;
      const failure = await run(ctx, work.root, lintStep([path]));
      if (!failure) {
        work.linted.set(path, before);
        return;
      }
      return { content: [...event.content, { type: 'text', text: `파일 수정은 적용됐지만 가드레일 검사에 실패했습니다.\n${failure}` }] };
    } catch (error) {
      return { content: [...event.content, { type: 'text', text: `파일 수정은 적용됐지만 RuboCop을 실행하지 못했습니다.\n${String(error)}` }] };
    }
  });

  pi.on('agent_before_settle', async (event, ctx) => {
    let failure = startError;
    if (work) {
      try {
        const current = await snapshot(ctx, work.root, work.head);
        const paths = changesSince(work.baseline, current);
        if (!paths.length) {
          work = undefined;
          return;
        }
        const steps: Step[] = [];
        const allLint = paths.some((path) => lintConfig.test(path) || path === 'bin/rubocop');
        const ruby = paths.filter((path) => rubyFile.test(path) && current.get(path)?.startsWith('file:') && work?.linted.get(path) !== current.get(path));
        if (allLint || ruby.length) steps.push(lintStep(allLint ? [] : ruby));
        const configChanged = paths.some((path) => packageConfig.test(path) || path === 'bin/packwerk-layer-probe');
        if (configChanged) steps.push(railsStep('Packwerk 설정', ['bin/packwerk', 'validate']));
        steps.push(railsStep('Packwerk 계층 경계', ['bin/packwerk', 'check']));
        if (configChanged) steps.push(railsStep('Packwerk 계층 probe', ['bin/packwerk-layer-probe']));
        steps.push(...await testSteps(work.root, paths, current));
        for (const step of steps) {
          failure = await run(ctx, work.root, step);
          if (failure) break;
        }
        if (!failure && changesSince(current, await snapshot(ctx, work.root, work.head)).length) {
          failure = '검사 도중 Rails 관련 파일이 다시 바뀌어 검사 결과가 더 이상 현재 변경을 보증하지 않습니다.';
        }
        if (!failure) {
          if (ctx.hasUI) ctx.ui.notify('Rails 가드레일 검사 통과', 'info');
          work = undefined;
          return;
        }
      } catch (error) {
        failure = String(error);
      }
    }
    if (!failure || ctx.signal?.aborted) return;
    const retry = !retried && Boolean(work);
    retried = true;
    const heading = retry ? '검증 실패: 수정 후 다시 검사하세요.' : '검증 실패: 작업을 검증 완료로 보고하지 마세요.';
    return {
      entries: [...event.entries, { type: 'custom_message' as const, customType: statusKey, content: `${heading}\n${failure}`, display: true }],
      ...(retry ? { continue: true } : {}),
    };
  });

  pi.on('agent_settled', (_event, ctx) => {
    retried = false;
    if (ctx.hasUI) ctx.ui.setStatus(statusKey, undefined);
  });
}

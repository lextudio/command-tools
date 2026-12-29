// node web/tests/git.mjs, after build.ps1: git in a file system in memory, against repositories of the git of this computer, whose http-backend answers.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

globalThis.self ??= globalThis; // The program is for workers of a browser.
self.location ??= { href: import.meta.url };
const folder = new URL('../../artifacts/browser/git/', import.meta.url);
const { createGit } = await import(new URL('git.js', folder));
const root = mkdtempSync(join(tmpdir(), 'web-git-')), site = 'https://example.com/';

let answer, at, reason, requests = [], refused = false;
const git = createGit(new WebAssembly.Module(readFileSync(new URL('program.wasm', folder))), {
	open({ method, address, protocol, body }) {
		const { pathname, search } = new URL(address);
		requests.push(`${method} ${pathname}${search} ${protocol}`);
		if (refused || !pathname.startsWith('/')) {
			reason = 'you may not';
			return 403;
		}
		const all = execFileSync('git', ['http-backend'], {
			input: body ?? '', maxBuffer: 1 << 28, env: {
				PATH: process.env.PATH, GIT_PROJECT_ROOT: root, GIT_HTTP_EXPORT_ALL: '1', PATH_INFO: pathname, QUERY_STRING: search.slice(1), REQUEST_METHOD: method, REMOTE_USER: 'ada',
				CONTENT_TYPE: `application/x-${pathname.split('/').pop()}-request`, CONTENT_LENGTH: String(body?.length ?? 0), ...(protocol && !isOld ? { GIT_PROTOCOL: protocol } : {}),
			},
		});
		const end = all.indexOf('\r\n\r\n');
		answer = all.subarray(end + 4);
		at = 0;
		const status = all.subarray(0, end).toString().match(/^Status: (\d+)/m);
		reason = 'there is no such repository';
		return status ? +status[1] : 200;
	},
	read(bytes) {
		const count = Math.min(bytes.length, answer.length - at, 1000); // As it may come.
		bytes.set(answer.subarray(at, at + count));
		at += count;
		return count;
	},
	reason: () => reason,
});
/** A server without version 2 of the protocol. */
let isOld = false;

const environment = { HOME: '/home', TERM: 'xterm', GIT_AUTHOR_NAME: 'Ada', GIT_AUTHOR_EMAIL: 'ada@example.com', GIT_COMMITTER_NAME: 'Ada', GIT_COMMITTER_EMAIL: 'ada@example.com' };
let errors = '';
function tryRun(where, args, columns, input) {
	let output = '';
	const decoder = new TextDecoder();
	errors = '';
	const code = git.run({ args, folder: where, environment, columns, input: input && new TextEncoder().encode(input), write(isError, bytes) {
		if (isError)
			errors += decoder.decode(bytes);
		else
			output += decoder.decode(bytes);
	} });
	if (process.env.TRACE)
		console.log(`$ git ${args.join(' ')}\n${output}${errors}(${code})`);
	return { code, output };
}
function run(where, ...args) {
	const { code, output } = tryRun(where, args);
	if (code !== 0)
		throw new Error(`git ${args.join(' ')} gave ${code}: ${errors}`);
	return output.trim();
}
const here = (where, ...args) => execFileSync('git', ['-c', 'user.name=Eve', '-c', 'user.email=eve@example.com', '-c', 'protocol.file.allow=always', '-c', 'init.defaultBranch=main', ...args], { cwd: where, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
function expect(value, wanted) {
	const isRight = wanted instanceof RegExp ? wanted.test(value) : value === wanted;
	if (!isRight)
		throw new Error(`${JSON.stringify(value)} instead of ${wanted}`);
}
const write = (path, text) => git.FS.writeFile(path, text), read = path => git.FS.readFile(path, { encoding: 'utf8' });

function makeRepository(name, commits, files = 1) {
	const bare = join(root, name + '.git'), work = join(root, 'work-' + name);
	here(root, 'init', '-q', '--bare', bare);
	here(bare, 'config', 'http.receivepack', 'true');
	here(bare, 'config', 'uploadpack.allowFilter', 'true');
	here(root, 'clone', '-q', bare, work);
	for (let i = 1; i <= commits; i++) {
		for (let k = 0; k < files; k++)
			execFileSync('sh', ['-c', 'echo "$1" >> "$2"', 'sh', `line ${i}`, `file${k}.txt`], { cwd: work });
		here(work, 'add', '.');
		here(work, 'commit', '-q', '-m', `Commit ${i}`);
	}
	here(work, 'push', '-q', 'origin', 'main');
	return { bare, work };
}

const tests = {
	'clones, commits, pushes and pulls'() {
		const { bare, work } = makeRepository('one', 30, 5);
		run('/work', 'clone', '--progress', site + 'one.git');
		expect(errors, /Cloning into 'one'[^]*remote: [^]*Receiving objects: 100%[^]*done\./);
		expect(requests.some(text => text.includes('version=2')), true);
		expect(run('/work/one', 'rev-parse', 'HEAD'), here(bare, 'rev-parse', 'main'));
		expect(run('/work/one', 'status', '--porcelain'), '');
		expect(run('/work/one', 'fsck'), '');
		write('/work/one/file1.txt', 'mine\n');
		write('/work/one/new.txt', 'new\n');
		run('/work/one', 'add', '.');
		run('/work/one', 'commit', '-q', '-m', 'Mine');
		run('/work/one', 'push', '--progress');
		expect(errors, /Writing objects: 100%[^]*main -> main/);
		expect(here(bare, 'log', '-1', '--format=%s %an', 'main'), 'Mine Ada');
		here(work, 'pull', '-q');
		execFileSync('sh', ['-c', 'echo theirs > file0.txt'], { cwd: work });
		here(work, 'commit', '-q', '-a', '-m', 'Theirs');
		here(work, 'tag', 'v1');
		here(work, 'push', '-q', '--tags', 'origin', 'main');
		write('/work/one/file2.txt', 'mine\n');
		run('/work/one', 'commit', '-q', '-a', '-m', 'Mine again');
		expect(tryRun('/work/one', ['push']).code, 1);
		expect(errors, /rejected[^]*fetch first/);
		run('/work/one', 'pull', '-q', '--rebase');
		expect(read('/work/one/file0.txt'), 'theirs\n');
		expect(run('/work/one', 'tag'), 'v1');
		run('/work/one', 'push', '-q');
		expect(here(bare, 'log', '-2', '--format=%s', 'main'), 'Mine again\nTheirs');
		run('/work/one', 'push', '-q', '-u', 'origin', 'HEAD:refs/heads/topic');
		run('/work/one', 'push', '-q', 'origin', '--delete', 'topic');
		expect(here(bare, 'branch'), '* main');
		expect(run('/work/one', 'ls-remote', '--heads', 'origin'), /refs\/heads\/main$/);
		run('/work/one', 'fetch', '--all', '--prune');
	},

	'clones a part of the history, and the rest later'() {
		run('/work', 'clone', '-q', '--depth', '3', site + 'one', 'shallow');
		expect(run('/work/shallow', 'rev-list', '--count', 'HEAD'), '3');
		run('/work/shallow', 'fetch', '-q', '--deepen', '2');
		expect(run('/work/shallow', 'rev-list', '--count', 'HEAD'), '5');
		write('/work/shallow/file3.txt', 'shallow\n');
		run('/work/shallow', 'commit', '-q', '-a', '-m', 'Shallow');
		run('/work/shallow', 'push', '-q');
		run('/work/shallow', 'fetch', '-q', '--unshallow');
		expect(run('/work/shallow', 'rev-list', '--count', 'HEAD'), here(join(root, 'one.git'), 'rev-list', '--count', 'main'));
	},

	'fetches files when they are needed'() {
		run('/work', 'clone', '-q', '--filter=blob:none', site + 'one', 'partial');
		expect(run('/work/partial', 'show', 'HEAD~20:file1.txt'), /^line 1\n/);
	},

	'speaks with an old server'() {
		isOld = true;
		try {
			run('/work', 'clone', '-q', '--depth', '2', site + 'one', 'old');
			run('/work/old', 'fetch', '-q', '--unshallow');
			run('/work', 'clone', '-q', site + 'one', 'old2');
			expect(run('/work/old', 'rev-parse', 'HEAD'), run('/work/old2', 'rev-parse', 'HEAD'));
			run('/work/old', 'fsck');
		} finally {
			isOld = false;
		}
	},

	'has submodules'() {
		const inner = makeRepository('inner', 2), outer = makeRepository('outer', 1);
		here(outer.work, 'submodule', 'add', '-q', inner.bare, 'parts/inner');
		here(outer.work, 'config', '-f', '.gitmodules', 'submodule.parts/inner.url', '../inner.git');
		here(outer.work, 'commit', '-q', '-a', '-m', 'A part');
		here(outer.work, 'push', '-q');
		run('/work', 'clone', '--progress', '--recurse-submodules', site + 'outer.git');
		expect(errors, /Submodule 'parts\/inner' \(https:\/\/example\.com\/inner\.git\) registered[^]*Cloning into '[^']*parts\/inner'[^]*Receiving objects: 100%/);
		expect(read('/work/outer/parts/inner/file0.txt'), 'line 1\nline 2\n');
		expect(run('/work/outer', 'submodule', 'status'), /^[0-9a-f]{40} parts\/inner \(/);
		expect(run('/work/outer/parts', 'submodule', 'foreach', '--quiet', 'git', 'rev-parse', '--show-toplevel'), '/work/outer/parts/inner');
		run('/work', 'clone', '-q', site + 'outer.git', 'late');
		run('/work/late', 'submodule', 'update', '--init');
		run('/work/late', 'submodule', 'add', site + 'one', 'one');
		expect(run('/work/late', 'status', '--short'), 'M  .gitmodules\nA  one');
	},

	'says why something fails'() {
		expect(tryRun('/work', ['clone', site + 'nothing']).code, 128);
		expect(errors, "Cloning into 'nothing'...\nfatal: there is no such repository\n");
		expect(git.FS.analyzePath('/work/nothing').exists, false);
		refused = true;
		expect(tryRun('/work/one', ['push', 'origin', 'main']).code, 128);
		refused = false;
		expect(errors, 'fatal: you may not\n');
		expect(tryRun('/work', ['clone', 'git@example.com:two']).code, 128);
		expect(tryRun('/work/one', ['nothing']).code, 1);
		expect(errors, /^git: 'nothing' is not a git command/);
	},

	'works with branches'() {
		const at = '/work/branches';
		run('/work', 'init', '-q', '-b', 'main', at);
		expect(errors, '');
		write(at + '/a.txt', 'a\n');
		run(at, 'add', '.');
		run(at, 'commit', '-q', '-m', 'First');
		run(at, 'switch', '-q', '-c', 'topic');
		write(at + '/a.txt', 'topic\n');
		run(at, 'commit', '-q', '-a', '-m', 'Topic');
		run(at, 'switch', '-q', 'main');
		write(at + '/a.txt', 'main\n');
		run(at, 'commit', '-q', '-a', '-m', 'Main');
		expect(tryRun(at, ['rebase', 'topic']).code, 1);
		write(at + '/a.txt', 'both\n');
		run(at, 'add', '.');
		run(at, 'rebase', '--continue');
		expect(run(at, 'log', '--format=%s'), 'Main\nTopic\nFirst');
		write(at + '/a.txt', 'later\n');
		run(at, 'stash');
		run(at, 'stash', 'pop');
		run(at, 'gc', '-q');
		expect(run(at, 'status', '--short'), 'M a.txt');
		expect(tryRun(at, ['diff'], 80).output, /\x1b\[32m\+/);
		expect(tryRun(at, ['apply', '--cached', '-'], null, tryRun(at, ['diff']).output).code, 0);
		expect(run(at, 'status', '--short'), 'M  a.txt');
		expect(tryRun(at, ['commit', '-q', '-F', '-'], null, 'From the input\n').code, 0);
		expect(run(at, 'log', '-1', '--format=%s'), 'From the input');
	},
};

git.FS.mkdirTree('/home');
git.FS.mkdirTree('/work');
let failed = 0;
try {
	for (const [name, test] of Object.entries(tests)) {
		const start = performance.now();
		try {
			test();
			console.log(`passed: ${name} (${Math.round(performance.now() - start)} ms)`);
		} catch (e) {
			failed++;
			console.log(`FAILED: ${name}\n${e.stack}`);
		}
	}
} finally {
	rmSync(root, { recursive: true });
}
process.exitCode = failed ? 1 : 0;

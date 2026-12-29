// node web/tests/commands.mjs [part of a name], after build.ps1
import { readFileSync } from 'node:fs';
import { Worker as NodeWorker } from 'node:worker_threads';

const built = new URL('../../artifacts/browser/', import.meta.url);
const { MemoryFiles } = await import(new URL('memory-files.js', built));
const { runWasi } = await import(new URL('wasi.js', built));
const { applyChanges, takeChanges } = await import(new URL('changes.js', built));
const { Commands } = await import(new URL('client.js', built));
const commands = JSON.parse(readFileSync(new URL('commands.json', built)));
const encoder = new TextEncoder(), decoder = new TextDecoder();

const modules = new Map();
const pathOf = name => new URL(Object.keys(commands).find(file => commands[file].includes(name)), built);
function moduleOf(name) {
	const path = pathOf(name);
	if (!modules.has(path.href))
		modules.set(path.href, new WebAssembly.Module(readFileSync(path)));
	return modules.get(path.href);
}

let FS;
function run(folder, [name, ...args], input = '', isTerminal = false) {
	const texts = [[], []];
	let rest = typeof input === 'string' ? encoder.encode(input) : input;
	const code = runWasi(moduleOf(name), {
		FS, folder, isTerminal, environment: { HOME: '/home', LANG: 'en_US.UTF-8' }, args: pathOf(name).href.endsWith('/coreutils.wasm') ? ['coreutils', name, ...args] : [name, ...args],
		read(bytes) {
			const part = rest.subarray(0, bytes.length);
			bytes.set(part);
			rest = rest.subarray(part.length);
			return part.length;
		},
		write: (isError, bytes) => texts[+isError].push(bytes),
	});
	const [output, error] = texts.map(parts => Buffer.concat(parts));
	return { code, output, text: decoder.decode(output), error: decoder.decode(error) };
}

function expect(value, wanted, what = '') {
	const isRight = wanted instanceof RegExp ? wanted.test(value) : value === wanted;
	if (!isRight)
		throw new Error(`${what}: ${JSON.stringify(value)} instead of ${wanted instanceof RegExp ? wanted : JSON.stringify(wanted)}`);
}
/** Runs a line, whose words have no spaces, in /work and compares what it writes. */
function check(line, wanted, { input, code = 0, error = '' } = {}) {
	const result = run('/work', line.split(' '), input);
	expect(result.error, error, line);
	expect(result.code, code, line);
	expect(result.text, wanted, line);
}
const read = path => FS.readFile(path, { encoding: 'utf8' });
const exists = path => {
	try {
		return !!FS.lookupPath(path);
	} catch {
		return false;
	}
};

function makeFiles() {
	FS = new MemoryFiles();
	FS.mkdirTree('/work/sub/deep');
	FS.mkdirTree('/tmp');
	FS.mkdirTree('/home');
	FS.writeFile('/work/a.txt', 'pear\napple\npear\nfig\n');
	FS.writeFile('/work/n.txt', '10\n9\n2\n');
	FS.writeFile('/work/t.txt', 'b\tone\na\ttwo\n');
	FS.writeFile('/work/sub/x.txt', 'x\n');
	FS.writeFile('/work/sub/deep/y.cs', 'class Y { }\n');
}

class PageWorker extends NodeWorker {
	constructor() {
		super(new URL('worker.mjs', import.meta.url), { env: { WORKER: new URL('worker.js', built).href } });
		this.on('message', data => this.onmessage?.({ data }));
		this.on('error', e => this.onerror?.(e));
	}
}
const inPage = async (commands, name, args, more = {}) => {
	const texts = ['', ''];
	const result = await commands.run({ name, args, folder: '/work', write: (isError, bytes) => { texts[+isError] += decoder.decode(bytes); }, ...more });
	return { ...result, text: texts[0], error: texts[1] };
};

const tests = {
	'coreutils: read files'() {
		check('cat a.txt n.txt', 'pear\napple\npear\nfig\n10\n9\n2\n');
		check('cat', 'in\n', { input: 'in\n' });
		check('head -n 1 a.txt', 'pear\n');
		check('tail -n 1 a.txt', 'fig\n');
		check('tac n.txt', '2\n9\n10\n');
		check('nl n.txt', /^ +1\t10\n +2\t9\n +3\t2\n$/);
		check('wc -l a.txt', '4 a.txt\n');
		check('od -An -c n.txt', /1 +0 +\\n +9/);
		check('base64 n.txt', 'MTAKOQoyCg==\n');
		check('base32 n.txt', /^GEYA/);
		check('basenc --base16 n.txt', '31300A390A320A\n');
		check('cat nothing.txt', '', { code: 1, error: /^cat: nothing\.txt: No such file or directory/ });
	},
	'coreutils: work with lines'() {
		check('sort a.txt', 'apple\nfig\npear\npear\n');
		check('sort -n n.txt', '2\n9\n10\n');
		check('sort -u -r a.txt', 'pear\nfig\napple\n');
		check('uniq -c', /^ +2 a\n +1 b\n$/, { input: 'a\na\nb\n' });
		check('cut -f2 t.txt', 'one\ntwo\n');
		check('tr a-z A-Z', 'ABC\n', { input: 'abc\n' });
		check('paste -d, n.txt n.txt', '10,10\n9,9\n2,2\n');
		FS.writeFile('/work/sorted.txt', '1 one\n2 two\n');
		check('join - sorted.txt', '2 zwei two\n', { input: '2 zwei\n3 drei\n' });
		check('comm -12 - sorted.txt', '2 two\n', { input: '2 two\n3 three\n' });
		check('expand -t 4 t.txt', 'b   one\na   two\n');
		check('unexpand -a', '\tx\n', { input: '        x\n' });
		check('fold -w 2', 'ab\nc\n', { input: 'abc\n' });
		check('fmt -w 5', 'a b\nc d\n', { input: 'a b c d\n' });
		check('pr -t n.txt', '10\n9\n2\n');
		check('ptx -G', /./, { input: 'one two\n' });
		check('tsort', 'a\nb\n', { input: 'a b\n' });
		expect(run('/work', ['shuf', 'a.txt']).text.split('\n').sort().join(), ',apple,fig,pear,pear');
	},
	'coreutils: change files'() {
		check('cp a.txt copy.txt', '');
		expect(read('/work/copy.txt'), read('/work/a.txt'));
		check('mv copy.txt sub', '');
		check('rm sub/copy.txt', '');
		expect(exists('/work/sub/copy.txt'), false);
		check('mkdir -p d/e/f', '');
		check('rmdir d/e/f', '');
		check('mv d g', '');
		expect(exists('/work/g/e'), true);
		check('rm -r g', '');
		check('touch new.txt', '');
		check('truncate -s 3 new.txt', '');
		expect(read('/work/new.txt'), '\0\0\0');
		check('unlink new.txt', '');
		check('tee tee.txt', 'both\n', { input: 'both\n' });
		check('tee -a tee.txt', 'more\n', { input: 'more\n' });
		expect(read('/work/tee.txt'), 'both\nmore\n');
		check('split -l 2 a.txt part-', '');
		expect(read('/work/part-ab'), 'pear\nfig\n');
		check('csplit -s n.txt 2', '');
		expect(read('/work/xx01'), '9\n2\n');
		check('mktemp -p /tmp', /^\/tmp\/tmp\.\w+\n$/);
		check('rm nothing.txt', '', { code: 1, error: /^rm: .*nothing\.txt/ });
		check('rmdir sub', '', { code: 1, error: /not empty/ });
		check('sort -o a.txt a.txt', '');
		expect(read('/work/a.txt'), 'apple\nfig\npear\npear\n');
	},
	'coreutils: list folders'() {
		check('ls', 'a.txt\nn.txt\nsub\nt.txt\n');
		check('ls -a sub', '.\n..\ndeep\nx.txt\n');
		check('ls -R sub', 'sub:\ndeep\nx.txt\n\nsub/deep:\ny.cs\n');
		check('ls -l a.txt', /^-.* 20 .* a\.txt\n$/);
		check('dir', /a\.txt/);
		check('vdir', /a\.txt/);
		expect(run('/work', ['ls', '--color=auto', '-d', 'sub'], '', true).text, /\x1b\[[\d;]*msub/);
	},
	'coreutils: calculate and print'() {
		check('echo hi there', 'hi there\n');
		check('printf %05d\\n 42', '00042\n');
		check('seq 3', '1\n2\n3\n');
		check('expr 6 * 7', '42\n');
		check('factor 60', '60: 2 2 3 5\n');
		check('numfmt --to=iec 2048', /^2\.0K\n$/);
		check('basename /x/y.txt .txt', 'y\n');
		check('dirname /x/y.txt', '/x\n');
		check('pathchk a.txt', '');
		check('date -u -d @0 +%Y-%m-%d', '1970-01-01\n');
		check('printenv HOME', '/home\n');
		check('sleep 0.02', '');
		check('true', '');
		check('false', '', { code: 1 });
		check('test -f a.txt', '');
		check('test -d a.txt', '', { code: 1 });
		check('[ -d sub ]', '');
	},
	'coreutils: checksums'() {
		check('md5sum a.txt', /^[0-9a-f]{32} {2}a\.txt\n$/);
		check('sha1sum', 'a9993e364706816aba3e25717850c26c9cd0d89d  -\n', { input: 'abc' });
		check('sha224sum a.txt', /^[0-9a-f]{56} /);
		check('sha256sum', 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  -\n', { input: 'abc' });
		check('sha384sum a.txt', /^[0-9a-f]{96} /);
		check('sha512sum a.txt', /^[0-9a-f]{128} /);
		check('b2sum a.txt', /^[0-9a-f]{128} /);
		check('cksum a.txt', /^\d+ 20 a\.txt\n$/);
		check('sum a.txt', /^\d+ +1 /);
	},

	'finds its folder'() {
		check('pwd', '/work\n');
		check('realpath a.txt sub/../n.txt', '/work/a.txt\n/work/n.txt\n');
		check('readlink -f sub/x.txt', '/work/sub/x.txt\n');
		expect(run('/work/sub', ['cat', '../a.txt', '/work/n.txt', 'x.txt']).text, read('/work/a.txt') + '10\n9\n2\nx\n');
		expect(run('/', ['cat', 'work/n.txt']).text, '10\n9\n2\n');
		expect(run('/work/sub', ['ls', '/']).text, 'home\ntmp\nwork\n');
		expect(run('/work/sub', ['cat', 'a.txt']).code, 1);
	},
	'copies folders'() {
		check('cp -r sub sub2', '');
		expect(read('/work/sub2/deep/y.cs'), 'class Y { }\n');
		check('cp -r /work/sub /work/sub2 /tmp', '');
		expect(read('/tmp/sub2/x.txt'), 'x\n');
	},
	'leaves bytes as they are'() {
		const bytes = Uint8Array.from({ length: 200000 }, (_, i) => i * 7 & 255);
		FS.writeFile('/work/bytes', bytes);
		expect(Buffer.compare(run('/work', ['cat', 'bytes']).output, bytes), 0);
		expect(Buffer.compare(run('/work', ['cat'], bytes).output, bytes), 0);
		check('split -b 65536 bytes b-', '');
		expect(Buffer.compare(run('/work', ['cat', 'b-aa', 'b-ab', 'b-ac', 'b-ad']).output, bytes), 0);
	},
	'has every command of the list'() {
		// These have no --help. The test of diffutils runs diff.
		const without = ['[', 'test', 'true', 'false', 'echo', 'printf', 'diff'];
		for (const file of Object.keys(commands)) {
			for (const name of commands[file].filter(name => !without.includes(name)))
				expect(run('/work', [name, '--help']).code, 0, `${name} --help`);
		}
	},

	'grep: finds text'() {
		check('grep -n pear a.txt', '1:pear\n3:pear\n');
		check('grep -rl class .', './sub/deep/y.cs\n');
		check('grep -E ^(fig|apple)$ a.txt', 'apple\nfig\n');
		check('grep -c -v pear', '1\n', { input: 'pear\nfig\n' });
		check('grep -i PEAR /work/a.txt', 'pear\npear\n');
		check('grep nothing a.txt', '', { code: 1 });
	},
	'find: finds files'() {
		expect(run('/work', ['find', '.', '-name', '*.cs']).text, './sub/deep/y.cs\n');
		expect(run('/work', ['find', 'sub', '-type', 'd']).text, 'sub\nsub/deep\n');
		expect(run('/work', ['find', '/work/sub', '-type', 'f', '-size', '-1k']).code, 0);
		expect(run('/work', ['find', '.', '-name', 'x.txt', '-delete']).code, 0);
		expect(exists('/work/sub/x.txt'), false);
	},
	'sed: changes text'() {
		check('sed s/pear/plum/ a.txt', 'plum\napple\nplum\nfig\n');
		check('sed -n 2p', 'b\n', { input: 'a\nb\n' });
		check('sed -i s/x/z/ sub/x.txt', '');
		expect(read('/work/sub/x.txt'), 'z\n');
	},
	'diffutils: compare files'() {
		FS.writeFile('/work/b.txt', 'pear\nplum\npear\nfig\n');
		check('diff a.txt b.txt', '2c2\n< apple\n---\n> plum\n', { code: 1 });
		check('diff -u a.txt b.txt', /^--- a\.txt.*\n\+\+\+ b\.txt.*\n@@ -1,4 \+1,4 @@\n pear\n-apple\n\+plum\n/, { code: 1 });
		check('diff a.txt a.txt', '');
		check('cmp a.txt b.txt', /differ/, { code: 1 });
	},

	'changes go to the other side'() {
		const other = new MemoryFiles(), here = new Map(), there = new Map();
		const send = () => applyChanges(other, there, takeChanges(FS, here));
		const list = FS => [...takeChanges(FS, new Map()).map(([path, content]) => `${path}=${content === true ? 'folder' : decoder.decode(content)}`)].sort().join('\n');
		send();
		expect(list(other), list(FS));
		FS.mkdirTree('/work/empty/one');
		FS.unlink('/work/a.txt');
		FS.mkdir('/work/a.txt');
		FS.unlink('/work/sub/deep/y.cs');
		FS.rmdir('/work/sub/deep');
		FS.writeFile('/work/sub/deep', 'a file now');
		FS.writeFile('/work/n.txt', '11\n9\n2\n'); // As long as before.
		send();
		expect(list(other), list(FS));
		expect(takeChanges(FS, here).length, 0);
		expect(takeChanges(other, there).length, 0);
	},
	async 'shares its files with git'() {
		globalThis.self ??= globalThis; // git's program is for workers of a browser.
		self.location ??= { href: import.meta.url };
		const { createGit } = await import(new URL('git/git.js', built)), { createCommands } = await import(new URL('commands.js', built));
		const git = createGit(new WebAssembly.Module(readFileSync(new URL('git/program.wasm', built))), {}), encoded = [];
		const inFolder = { folder: '/work', environment: { HOME: '/home', GIT_AUTHOR_NAME: 'Ada', GIT_AUTHOR_EMAIL: 'a@b', GIT_COMMITTER_NAME: 'Ada', GIT_COMMITTER_EMAIL: 'a@b' }, write: (_, bytes) => encoded.push(Buffer.from(bytes.buffer, bytes.byteOffset, bytes.length)) };
		git.FS.mkdirTree('/work');
		git.FS.mkdirTree('/home');
		const { fetch } = globalThis;
		globalThis.fetch = async address => new Response(readFileSync(address), { headers: { 'Content-Type': 'application/wasm' } });
		try {
			const commands = await createCommands(git.FS);
			const runGit = (...args) => expect(git.run({ ...inFolder, args }), 0, `git ${args}`);
			runGit('init', '-q');
			expect(await commands.run({ ...inFolder, name: 'tee', args: ['made.txt'], input: encoder.encode('made\n') }), 0);
			expect(await commands.run({ ...inFolder, name: 'mkdir', args: ['folder'] }), 0);
			expect(await commands.run({ ...inFolder, name: 'mv', args: ['made.txt', 'folder'] }), 0);
			runGit('add', '.');
			runGit('commit', '-q', '-m', 'Made');
			encoded.length = 0;
			runGit('ls-files');
			expect(await commands.run({ ...inFolder, name: 'cat', args: ['folder/made.txt'] }), 0);
			expect(decoder.decode(Buffer.concat(encoded)), 'folder/made.txt\nmade\n');
		} finally {
			globalThis.fetch = fetch;
		}
	},
	async 'worker: runs commands over the files of the page'() {
		const page = new Commands(FS, { createWorker: () => new PageWorker(), isWanted: path => !path.startsWith('/tmp') });
		try {
			const sorted = await inPage(page, 'sort', ['work/a.txt'], { folder: '/', limit: 1 << 26 });
			expect(sorted.text, 'apple\nfig\npear\npear\n');
			expect((await inPage(page, 'uniq', ['-c'], { input: encoder.encode(sorted.text) })).text, /1 apple\n.*1 fig\n.*2 pear\n/);
			expect((await inPage(page, 'mkdir', ['-p', '/work/made/inner'])).code, 0);
			expect(exists('/work/made/inner'), true);
			expect((await inPage(page, 'rm', ['-r', '/work/made', '/work/sub'])).code, 0);
			expect(exists('/work/made') || exists('/work/sub'), false);
			FS.writeFile('/work/later.txt', 'later\n');
			expect((await inPage(page, 'cat', ['/work/later.txt'])).text, 'later\n');
			const failed = await inPage(page, 'cat', ['/work/nothing']);
			expect(failed.code, 1);
			expect(failed.error, /No such file/);
		} finally {
			page.close();
		}
	},
	async 'worker: can be stopped, and stops at the limit'() {
		const page = new Commands(FS, { createWorker: () => new PageWorker() });
		try {
			const stop = new AbortController(), start = performance.now();
			setTimeout(() => stop.abort(), 300);
			expect((await inPage(page, 'sleep', ['30'], { stopped: stop.signal })).code, 130);
			expect(performance.now() - start < 10000, true);
			let size = 0;
			const endless = await page.run({ name: 'yes', folder: '/work', limit: 1 << 26, write: (_, bytes) => { size += bytes.length; } });
			expect(endless.isFull, true);
			expect(size <= 1 << 26, true);
			expect((await inPage(page, 'cat', ['/work/n.txt'])).text, '10\n9\n2\n');
		} finally {
			page.close();
		}
	},
};

let failed = 0, passed = 0;
for (const [name, test] of Object.entries(tests)) {
	if (!name.includes(process.argv[2] ?? ''))
		continue;
	makeFiles();
	const start = performance.now();
	try {
		await test();
		passed++;
		console.log(`passed: ${name} (${Math.round(performance.now() - start)} ms)`);
	} catch (e) {
		failed++;
		console.log(`FAILED: ${name}\n${e.stack}`);
	}
}
console.log(`${passed} passed, ${failed} failed`);
process.exitCode = failed || !passed ? 1 : 0;

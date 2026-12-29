// The commands in a worker with files of its own, one command at a time. client.js talks to it.
import { applyChanges, buffersOf, takeChanges } from './changes.js';
import { MemoryFiles } from './memory-files.js';
import { runWasi } from './wasi.js';

const FS = new MemoryFiles(), known = new Map();
const commands = await (await fetch(new URL('commands.json', import.meta.url))).json();
const modules = new Map();

/** Several commands may be one program, which is loaded when the first is needed. */
function load(file) {
	if (!modules.has(file)) {
		const module = WebAssembly.compileStreaming(fetch(new URL(file, import.meta.url)));
		module.catch(() => modules.delete(file)); // To try it again.
		modules.set(file, module);
	}
	return modules.get(file);
}

onmessage = async ({ data: { name, args, folder, environment, input, isTerminal, changes } }) => {
	applyChanges(FS, known, changes);
	const file = Object.keys(commands).find(file => commands[file].includes(name));
	let module;
	try {
		module = await load(file);
	} catch (e) {
		postMessage({ kind: 'text', isError: true, bytes: new TextEncoder().encode(`${name}: ${file} did not load: ${e.message}\n`) });
		postMessage({ kind: 'ended', code: 126, changes: [] });
		return;
	}
	FS.mkdirTree('/tmp');
	const code = runWasi(module, {
		FS, folder, environment, isTerminal,
		args: file === 'coreutils.wasm' ? ['coreutils', name, ...args] : [name, ...args],
		read(bytes) {
			const part = input.subarray(0, bytes.length);
			bytes.set(part);
			input = input.subarray(part.length);
			return part.length;
		},
		write: (isError, bytes) => postMessage({ kind: 'text', isError, bytes }, [bytes.buffer]),
	});
	const changed = takeChanges(FS, known);
	postMessage({ kind: 'ended', code, changes: changed }, buffersOf(changed));
};
postMessage({ kind: 'ready' });

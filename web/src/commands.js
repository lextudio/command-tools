// Finds, loads and runs the commands of uutils in a worker. The files are a MemoryFiles, or the FS of createGit: then git and they share one copy.
import { runWasi } from './wasi.js';

/** @param folder the address of the folder with commands.json and the programs */
export async function createCommands(FS, folder = new URL('.', import.meta.url)) {
	const commands = await (await fetch(new URL('commands.json', folder))).json();
	const files = new Map(Object.entries(commands).flatMap(([file, names]) => names.map(name => [name, file])));
	const modules = new Map();
	/** Several commands may be one program, which is loaded when the first is needed. */
	const load = file => {
		if (!modules.has(file)) {
			const module = WebAssembly.compileStreaming(fetch(new URL(file, folder)));
			module.catch(() => modules.delete(file)); // To try it again.
			modules.set(file, module);
		}
		return modules.get(file);
	};
	return {
		names: [...files.keys()],
		/** Gives the exit code. `input` has the bytes of the standard input, `write(isError, bytes)` gets what the command writes. */
		async run({ name, args = [], folder, environment, input = new Uint8Array(), isTerminal, write }) {
			const file = files.get(name);
			let module;
			try {
				module = await load(file);
			} catch (e) {
				write(true, new TextEncoder().encode(`${name}: ${file ?? 'no program'} did not load: ${e.message}\n`));
				return 126;
			}
			FS.mkdirTree('/tmp');
			return runWasi(module, {
				FS, folder, environment, isTerminal, write,
				args: file === 'coreutils.wasm' ? ['coreutils', name, ...args] : [name, ...args],
				read(bytes) {
					const part = input.subarray(0, bytes.length);
					bytes.set(part);
					input = input.subarray(part.length);
					return part.length;
				},
			});
		},
	};
}

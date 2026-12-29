// Runs the commands for a page, whose files they see and change.
import { applyChanges, buffersOf, takeChanges } from './changes.js';

export class Commands {
	#FS;
	#isWanted;
	#createWorker;
	/** { worker, known, ready }: a stopped one is not used again. */
	#current = null;
	#isBusy = false;

	/**
	 * @param FS the page's files: Emscripten's FS, or a MemoryFiles
	 * @param isWanted says for a path whether the commands get that file or folder
	 */
	constructor(FS, { isWanted, createWorker = () => new Worker(new URL('worker.js', import.meta.url), { type: 'module', name: 'Commands' }) } = {}) {
		this.#FS = FS;
		this.#isWanted = isWanted;
		this.#createWorker = createWorker;
	}

	/** Starts the worker, which `run` would do. Loads no command yet. */
	start() {
		if (!this.#current) {
			const worker = this.#createWorker();
			const ready = new Promise((resolve, reject) => {
				worker.onmessage = resolve;
				worker.onerror = e => reject(new Error(e.message ?? 'The worker did not load'));
			});
			const current = this.#current = { worker, known: new Map(), ready };
			ready.catch(() => this.#stop(current));
		}
		return this.#current.ready;
	}

	/** Ends the worker. */
	close() { this.#stop(this.#current); }

	#stop(current) {
		current?.worker.terminate();
		if (this.#current === current)
			this.#current = null;
	}

	/**
	 * Runs a command to its end, one at a time.
	 * @param options
	 * `write(isError, bytes)` gets what it writes. `input` is all of its standard input.
	 * `stopped`, an AbortSignal, ends it, and so does more output than `limit`, for a pipe. The page then gets nothing of what it did to files.
	 * @returns `code`, 130 if it was stopped, and `isFull` if the limit was reached
	 */
	async run({ name, args = [], folder, environment = {}, input = new Uint8Array(), isTerminal = false, write, stopped, limit = Infinity }) {
		if (this.#isBusy)
			throw new Error('A command runs already.');
		this.#isBusy = true;
		try {
			await this.start();
			if (stopped?.aborted)
				return { code: 130, isFull: false };
			return await new Promise((resolve, reject) => {
				const current = this.#current, { worker, known } = current;
				let size = 0;
				const end = (action, value) => {
					worker.onmessage = worker.onerror = null;
					stopped?.removeEventListener('abort', stop);
					action(value);
				};
				const breakOff = (action, value) => {
					this.#stop(current);
					end(action, value);
				};
				const stop = () => breakOff(resolve, { code: 130, isFull: false });
				stopped?.addEventListener('abort', stop);
				worker.onerror = e => breakOff(reject, new Error(`${name}: ${e.message}`));
				worker.onmessage = ({ data }) => {
					if (data.kind === 'ended') {
						// What the page does not want stays with the worker.
						applyChanges(this.#FS, known, data.changes.filter(([path]) => this.#isWanted?.(path) ?? true));
						end(resolve, { code: data.code, isFull: false });
						return;
					}
					size += data.isError ? 0 : data.bytes.length;
					if (size > limit)
						breakOff(resolve, { code: 1, isFull: true });
					else
						write(data.isError, data.bytes);
				};
				const changes = takeChanges(this.#FS, known, this.#isWanted);
				worker.postMessage({ name, args, folder, environment, input, isTerminal, changes }, buffersOf(changes));
			});
		} finally {
			this.#isBusy = false;
		}
	}
}

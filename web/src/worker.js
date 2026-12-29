// The commands in a worker with files of its own, one command at a time. client.js talks to it.
import { applyChanges, buffersOf, takeChanges } from './changes.js';
import { createCommands } from './commands.js';
import { MemoryFiles } from './memory-files.js';

const FS = new MemoryFiles(), known = new Map();
const commands = await createCommands(FS);

onmessage = async ({ data: { changes, ...command } }) => {
	applyChanges(FS, known, changes);
	const code = await commands.run({ ...command, write: (isError, bytes) => postMessage({ kind: 'text', isError, bytes }, [bytes.buffer]) });
	const changed = takeChanges(FS, known);
	postMessage({ kind: 'ended', code, changes: changed }, buffersOf(changed));
};
postMessage({ kind: 'ready' });

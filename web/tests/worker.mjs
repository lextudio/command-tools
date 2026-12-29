// What a browser gives a worker and Node does not, then the worker itself.
import { readFile } from 'node:fs/promises';
import { parentPort } from 'node:worker_threads';

globalThis.fetch = async address => new Response(await readFile(address), { headers: { 'Content-Type': `${address}`.endsWith('.wasm') ? 'application/wasm' : 'application/json' } });
globalThis.postMessage = (message, moved) => parentPort.postMessage(message, moved);
globalThis.onmessage = null;
parentPort.on('message', data => globalThis.onmessage({ data }));
await import(process.env.WORKER);

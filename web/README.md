# LeXtudio.CommandTools.Web

The usual commands of a shell for a web page: coreutils (`ls`, `cp`, `sort`, `wc` ...), `grep`, `find`, `sed`, `diff` and `cmp` of [uutils](https://github.com/uutils),
compiled to WebAssembly (WASI preview 1). A worker runs them over files in memory. The package has only files:

| Folder | Content |
|---|---|
| `browser/` | the programs (`*.wasm`), `commands.json` with the commands of each, and the scripts |
| `licenses/` | the licenses of all packages of Rust in the programs, of Rust's own library and of the C library |
| `sources.json` | the versions of everything |

## Use

Serve `browser/` as it is. The page keeps the files, in Emscripten's `FS` or in a `MemoryFiles`:

```js
import { Commands } from './browser/client.js';
import { MemoryFiles } from './browser/memory-files.js';

const files = new MemoryFiles();
files.mkdirTree('/work');
files.writeFile('/work/a.txt', 'b\na\n');
const commands = new Commands(files);
const { code } = await commands.run({ name: 'sort', args: ['a.txt'], folder: '/work', write: (isError, bytes) => console.log(new TextDecoder().decode(bytes)) });
```

- A program is loaded when its first command runs. Commands run one at a time; for a pipe, give the output of one as `input` to the next, with a `limit`.
- The worker has a copy of the files. Before a command it gets what changed, and afterwards the page gets what the command changed, folders included.
- `stopped`, an `AbortSignal`, ends the worker, and so does reaching the limit. The page then gets none of the command's changes; the next command starts a new worker.
- `isWanted` leaves files out, for example those of a large SDK.
- `sleep` waits with a `SharedArrayBuffer`, so the page has to be cross-origin isolated for it.

`wasi.js` runs a program without a worker, for example in one that has the files already.

## What does not work

- Nothing starts another program: there is no `xargs`, and `find -exec` fails.
- Files have no links, owners or rights: `ln`, `chmod` and the like do not work.
- There are no threads, which `dd` and `sort -m` need.
- `commands.json` lists the commands that are meant to work; the programs have a few more.

## Build

On Linux with git, rustup, Node and the .NET SDK, as [the workflow](https://github.com/lextudio/command-tools/blob/master/.github/workflows/web.yml) does:

```sh
rustup toolchain install 1.101.0 --profile minimal --target wasm32-wasip1
pwsh web/build.ps1
node web/tests/run.mjs
pwsh web/pack.ps1
```

The projects are not patched. WASI has no current folder, so `start.c` is linked into every program and goes to the folder in `PWD` before `main`.

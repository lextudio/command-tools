# For the browser

The folder `browser/` of the package LeXtudio.CommandTools: programs in WebAssembly for a web worker, over files in memory.

| Files | Content |
|---|---|
| `*.wasm`, `commands.json` | coreutils (`ls`, `cp`, `sort`, `wc` ...), `grep`, `find`, `sed`, `diff` and `cmp` of [uutils](https://github.com/uutils) for WASI preview 1, and the commands of each program |
| `client.js`, `worker.js` | run these commands for a page |
| `commands.js`, `wasi.js`, `memory-files.js`, `changes.js` | the parts of it, for a worker of your own |
| `git/` | [git](https://git-scm.com): `program.js` and `program.wasm`, with `git.js` that runs them |

## The commands

Serve the folder as it is. The page keeps the files, in Emscripten's `FS` or in a `MemoryFiles`:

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

Nothing starts another program: there is no `xargs`, and `find -exec` fails. Files have no links, owners or rights: `ln`, `chmod` and the like do not work. There are no
threads, which `dd` and `sort -m` need. `commands.json` lists the commands that are meant to work; the programs have a few more.

## git

```js
import { createGit } from './browser/git/git.js';
import { createCommands } from './browser/commands.js';

const git = createGit(await WebAssembly.compileStreaming(fetch('browser/git/program.wasm')), request);
git.FS.mkdirTree('/home/me');
const code = git.run({
	args: ['clone', '--progress', 'https://github.com/lextudio/command-tools'], folder: '/home/me',
	environment: { HOME: '/home/me' }, write: (isError, bytes) => { },
});
const commands = await createCommands(git.FS); // The other commands, over the same files.
```

It needs a worker, as `run` returns when git has ended. `request` asks the server and waits for its answer; `git.js` describes it. How it waits is up to the page:
OpenDevelop has a second worker and shared memory for it. GitHub does not answer pages of other sites, so the requests need a server of the page's own site between them.

Everything that git does by itself works: branches, merges, rebases, stashes, history, `clone`, `fetch`, `pull` and `push` over HTTPS, shallow and partial clones,
and submodules. What needs another program does not: hooks, SSH, a pager, an editor (a message has to come with `-m` or `-F`), filters such as Git LFS, `git
submodule foreach` with a command for a shell, and repositories in another folder as remotes.

A page cannot run two programs at a time that write to each other, and git is made of such programs. The change on the branch `opendevelop` of our
[fork](https://github.com/lextudio/git/tree/opendevelop) is small:

- A child runs to its end, in a new instance of the same program, while its parent waits. A pipe is a file.
- git speaks HTTPS itself, in the form that it has for `git-remote-https`, whose place the page takes. What a server sends is taken apart while it is read, so
  there is progress.
- `git submodule` is a part of the program and not a script.

git, that change and `git.js`, which is a part of the same program, have the GPL 2. A page that only sends messages to a worker with git is a program of its own.

## Building

```sh
git submodule update --init
pwsh web/build.ps1             # on Linux; says what it needs
node web/tests/git.mjs
node web/tests/commands.mjs
pwsh package/pack.ps1 -Allow android,ios
```

`web/git/build.ps1` compiles git alone, also on macOS. `sources.json` has the versions of the compilers, and those of the submodules for the lists in the package.

The projects of uutils are not changed. WASI has no current folder, so `start.c` is linked into every program and goes to the folder in `PWD` before `main`. `git/zlib` is
zlib 1.4 without a change.

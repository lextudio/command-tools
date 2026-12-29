# web-git

[git](https://git-scm.com) itself for a web page: git 2.98.0 as one WebAssembly program for a worker. [OpenDevelop](https://github.com/lextudio/OpenDevelop) uses it
in its version for the browser. For Android there is [android-git](https://github.com/lextudio/android-git).

Everything that git does by itself works: branches, merges, rebases, stashes, history, `clone`, `fetch`, `pull` and `push` over HTTPS, shallow and partial clones,
and submodules. What needs another program does not: hooks, SSH, a pager, an editor (a message has to come with `-m` or `-F`), filters such as Git LFS, `git
submodule foreach` with a command for a shell, and repositories in another folder as remotes.

## How it works

A page cannot run two programs at a time that write to each other, and git is made of such programs. The change in `patches/` is small:

- A child runs to its end, in a new instance of the same program, while its parent waits. A pipe is a file.
- git speaks HTTPS itself, in the form that it has for `git-remote-https`, whose place the page takes. What a server sends is taken apart while it is read, so
  there is progress.
- `git submodule` is a part of the program and not a script.

`src/git.js` starts the instances over one file system in memory.

## The package

`LeXtudio.WebGit` is on lextudio's [GitHub Packages](https://github.com/orgs/lextudio/packages). `browser/` has `git.js`, `program.js` and `program.wasm`.

```js
import { createGit } from './git.js';

const git = createGit(await WebAssembly.compileStreaming(fetch('program.wasm')), request);
git.FS.mkdirTree('/home/me');
const code = git.run({
	args: ['clone', '--progress', 'https://github.com/lextudio/web-git'], folder: '/home/me',
	environment: { HOME: '/home/me' }, write: (isError, bytes) => { },
});
```

It needs a worker, as `run` returns when git has ended. `request` asks the server and waits for its answer; `src/git.js` describes it. How it waits is up to the page:
OpenDevelop has a second worker and shared memory for it. GitHub does not answer pages of other sites, so the requests need a server of the page's own site between them.
`FS` is Emscripten's MEMFS.

## Building

`pwsh ./build.ps1` compiles on Linux and macOS and says what it needs, `node tests/run.mjs` tests the result against the git of the computer, and `pwsh ./pack.ps1` makes
the package. To publish, change `Version` in the project and push the tag `v<version>`: CI builds and pushes the package, and adds the sources to a release.

For another version of git change `sources.json` with the checksum that the project publishes, build, and run the tests. `zlib/` is zlib 1.4 without a change.

## License

git, the change to it and `src/git.js`, which is a part of the same program, have the [GPL 2](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html), and so has the
package. zlib has its own license. The texts are in the package, and the sources in the [releases](https://github.com/lextudio/web-git/releases). A page that only
sends messages to the worker with git is a program of its own. The scripts and tests of this repository have the MIT license.

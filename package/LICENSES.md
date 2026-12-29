# Licenses

This package is a collection of separate programs. Each has its own license; `licenses.json` in the folder of a platform lists them with their versions and
sources, and `THIRD-PARTY-NOTICES` beside it has the texts. Who passes on the files of one platform needs only what that folder says.

- What LeXtudio wrote (scripts, the worker, the layer for WASI) has the MIT license, see `LICENSE`. The one exception is `browser/git/git.js`, which is a part of git's program.
- `browser/git/` is git, under the GNU General Public License, version 2.
- In `android/` the programs of git (`libgit*.so`) and `git-core/` have the same license as git. curl and Mbed TLS are compiled into `libgit-remote-http.so`; Mbed TLS is
  used there under the GPL, version 2 or later.
- curl has the curl license, jq the MIT license with parts under others, and ripgrep the Unlicense or the MIT license.
- `ios/` has libgit2 in it, under the GNU General Public License, version 2, with an exception that lets it be linked into any program, and LibXDiff, a part of libgit2, under the
  GNU Lesser General Public License, version 2.1 or later. Nothing else there is under the GPL.
- The commands of uutils have the MIT license, and the packages compiled into them permissive ones.

## Sources

The complete sources, with our changes and the scripts that compile them, are in https://github.com/lextudio/command-tools at the tag `v` and the version of this package,
and in its submodules: `git clone --recurse-submodules --branch v<version> https://github.com/lextudio/command-tools`. git is the submodule `externals/git`.

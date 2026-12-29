# Licenses

This package is a collection of separate programs. Each has its own license; `licenses.json` in the folder of a platform lists them with their versions and
sources, and `THIRD-PARTY-NOTICES` beside it has the texts. Who passes on the files of one platform needs only what that folder says.

- What LeXtudio wrote (scripts, the worker, the layer for WASI) has the MIT license, see `LICENSE`. The one exception is `browser/git/git.js`, which is a part of git's program.
- `browser/git/` is git, under the GNU General Public License, version 2.
- The commands of uutils have the MIT license, and the packages compiled into them permissive ones.

## Sources

The complete sources, with our changes and the scripts that compile them, are in https://github.com/lextudio/command-tools at the tag `v` and the version of this package,
and in its submodules: `git clone --recurse-submodules --branch v<version> https://github.com/lextudio/command-tools`. git is the submodule `externals/git`.

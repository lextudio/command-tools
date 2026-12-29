# command-tools

The usual commands of a shell (`ls`, `cp`, `sort`, `grep`, `find`, `sed` ...) and git for places where no program is installed, in one package for
[OpenDevelop](https://github.com/lextudio/OpenDevelop): its version for the browser first, then the tablets.

The commands are not written anew. They come from open-source projects; what is written here lets them run in their place. Our forks of the projects are the submodules in
`externals/`, each at the version that is used, with our changes as commits on the branch `opendevelop`.

| Platform | Folder | Commands from | State |
|---|---|---|---|
| Browser (WebAssembly) | [`web/`](web/README.md) | [uutils](https://github.com/uutils): coreutils, grep, findutils, sed, diffutils; [git](https://git-scm.com) | being set up |
| Android | [`android/`](android/README.md) | git, [ripgrep](https://github.com/BurntSushi/ripgrep), [jq](https://github.com/jqlang/jq), [curl](https://curl.se), beside the commands that the system has | being set up |
| iPad | [`ios/`](ios/README.md) | git by [libgit2](https://libgit2.org) | being set up |

`package/` makes the package `LeXtudio.CommandTools` of what the platforms have built, and checks what may be in it. It is not published yet. Until then git is in
[web-git](https://github.com/lextudio/web-git), [android-git](https://github.com/lextudio/android-git) and [embedded-git](https://github.com/lextudio/embedded-git), whose
history moves here.

## License

What is written here has the [MIT license](LICENSE), except `web/git/git.js`, which is a part of git's program and has the GPL 2. Each project keeps its own license;
[package/LICENSES.md](package/LICENSES.md) says how the package names them.

## Known vulnerabilities

Every build asks [osv.dev](https://osv.dev) for known vulnerabilities of what is compiled into the programs, with `check-vulnerabilities.ps1`. An entry that does not concern
a platform is in `vulnerabilities.json` with the reason; any other makes the run fail. The packages are made all the same.

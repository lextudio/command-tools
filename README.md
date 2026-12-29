# command-tools

The usual commands of a shell (`ls`, `cp`, `sort`, `grep`, `find`, `sed` ...) for places where no program can be started, packed for
[OpenDevelop](https://github.com/lextudio/OpenDevelop): its version for the browser first, then the tablets.

Nothing is written anew here. The commands come from open-source projects, built from fixed versions:

| Platform | Commands from | State |
|---|---|---|
| Browser (WebAssembly) | [uutils](https://github.com/uutils): coreutils, grep, findutils, sed, diffutils | being set up |
| Android | [ripgrep](https://github.com/BurntSushi/ripgrep), [jq](https://github.com/jqlang/jq), [curl](https://curl.se), beside the commands that the system has | planned |
| iPad | under examination | planned |

There is no package yet. git has repositories of its own: [web-git](https://github.com/lextudio/web-git), [android-git](https://github.com/lextudio/android-git)
and [embedded-git](https://github.com/lextudio/embedded-git).

## License

What is in this repository has the [MIT license](LICENSE). Each project keeps its own license, which goes along with its commands.

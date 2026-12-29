# git for the iPad

A `git` that runs in the process of its caller, because an application for iOS can start no program. It is
[libgit2](https://github.com/libgit2/libgit2) 1.9.8, unchanged (`externals/libgit2`), an own comparison of texts (`diff/`), and a program of about 4,900
lines of C in `git/` whose commands have the options and the output of the real git: clone, status, diff, add, commit, pull, push, fetch, merge, branch, switch, checkout, restore, reset, rm, log, show,
blame, remote, submodule, stash, tag, config, init, ls-files, ls-tree, cat-file, rev-parse, for-each-ref, diff-tree, ls-remote, apply and clean, also in the
forms for programs that an IDE's views use (`status --porcelain=v2 -z`, `log --format`, `--pathspec-from-file=-`). It has no rebase, cherry-pick, revert, hooks,
signatures, credential helpers, Git LFS and SSH. Every address is taken as one of HTTPS that ends with `.git`, also one for SSH; only this machine may use plain
HTTP.

The other platforms have git itself. That is not possible here: git's license, the GPL 2, does not go together with an application that is linked with it.

## How to use it

```csharp
int code = EmbeddedGit.Run("/path/of/a/folder", ["clone", "https://github.com/lextudio/DotUninstall"], new GitHost {
    Write = (text, isError) => Console.Write(text),
    Progress = progress => Console.WriteLine($"{progress.Name}: {progress.Phase} {progress.Done}/{progress.Total}"),
    Input = new MemoryStream(patch), // For a command that reads it, such as apply.
    GetCredential = address => new NetworkCredential("x-access-token", token),
}, cancellationToken);
```

A call blocks its thread until the command ends, and commands run one after the other. The process's current directory does not matter.
Requests go through `HttpClient`. Other languages can call `embedded_git_run` of [embedded_git.h](git/embedded_git.h).

In a project for iOS the package `LeXtudio.CommandTools` adds the assembly and links the native code. A test project on a desktop sets
`<CommandToolsPlatform>ios-tests</CommandToolsPlatform>` and gets the same assembly with git as a library for Windows, Linux and macOS.

## Building

```
git submodule update --init externals/libgit2
pwsh ./ios/build.ps1 library
pwsh ./ios/build.ps1 osx-arm64
dotnet test --project ios/tests
```

`build.ps1` says what each part needs. The tests compare with the git of the machine. CI builds the parts for Apple's systems only for a package.

To move to another libgit2, check out another tag in `externals/libgit2`, compare `git/git2_features.h` and the switches in `build.ps1` with libgit2's CMake
files, and run the tests.

## License

What is written here has the MIT license. libgit2 has the
[GPL 2 with a linking exception](https://github.com/libgit2/libgit2/blob/main/COPYING), which allows unlimited use of the compiled library in other programs.
One part of libgit2 is not used: LibXDiff in `deps/xdiff`, which compares and merges texts. Its files have the LGPL 2.1 or later, and libgit2's COPYING
[does not mention that](https://github.com/libgit2/libgit2/issues/7104), so the exception does not cover it. `diff/` is there in its place: libdiff of
[Game of Trees](https://gameoftrees.org) (three files of `externals/got/lib`), which has the ISC license, finds the lines that stay, and the hunks and the
merge are written here, from git's documentation and from what git answers. Nothing of it was taken from LibXDiff or from git, and changes to it must keep
to that. `diff/libdiff` has what OpenBSD offers and other systems do not, and the license of libdiff from the top of its files.

# android-git

The programs of [git](https://git-scm.com) for an Android application that wants to start them. [OpenDevelop](https://github.com/lextudio/OpenDevelop) uses them
on tablets. [embedded-git](https://github.com/lextudio/embedded-git) is for systems where no program can be started.

It is git 2.98.0 with the change in `patches/`, and HTTPS by curl 8.24.0 and Mbed TLS 4.1.2. There is no SSH, no Perl (`git send-email`, `git svn`), no Git LFS,
no translation and no pager or editor.

## The package

`LeXtudio.AndroidGit` is on lextudio's [GitHub Packages](https://github.com/orgs/lextudio/packages). It has programs for 64-bit ARM and Android 11 or later:

| Path | Content |
|---|---|
| `runtimes/android-arm64/native/` | `libgit.so`, `libgit-remote-http.so` and `libgit-sh-i18n--envsubst.so`: programs, not libraries. Android installs only files with such names |
| `git-core/` | git's scripts, for submodules and some merges |

An application may only start programs that were installed with it, so these three have to be unpacked at the installation (`android:extractNativeLibs="true"`).
At its start the application puts into one folder of its own

- the files of `git-core/`, which must be executable,
- links into its `nativeLibraryDir`: `git`, `git-upload-pack`, `git-receive-pack` and `git-upload-archive` to `libgit.so`, `git-remote-http` and `git-remote-https` to
  `libgit-remote-http.so`, and `git-sh-i18n--envsubst` to `libgit-sh-i18n--envsubst.so`. The folder has another name after each installation,

and sets for git and every program that starts it

| Variable | Value |
|---|---|
| `PATH` | the folder before the others |
| `GIT_EXEC_PATH` | the folder |
| `GIT_SSL_CAINFO` | one file with the certificates in `/apex/com.android.conscrypt/cacerts`, or before Android 14 `/system/etc/security/cacerts` |
| `GIT_TEMPLATE_DIR` | empty: there are no templates |
| `GIT_CONFIG_NOSYSTEM` | `1` |
| `HOME`, `TMPDIR` | folders that the application may write to |

Hooks run if they are scripts for a shell: the system's shell reads them, as Android does not let an application start them. Other hooks fail.

## Building

`pwsh ./build.ps1` compiles on Linux and macOS and says what it needs; `pwsh ./pack.ps1` makes the package. `tests/device.sh` checks the package in an application:
run it in that application, for example in OpenDevelop's terminal.

To publish, change `Version` in the project and push the tag `v<version>`: CI builds and pushes the package, and adds the sources to a release.

For another version of git, curl or Mbed TLS change `sources.json` with the checksum that the project publishes, build, and run the test. Security updates of all three
matter here, because no system updates them.

## License

git and the change to it have the GPL 2, and so has the package. curl has the curl license, and Mbed TLS is used under the GPL 2 or later: OpenSSL's license does not
allow a program that has it and git in one file. The texts are in the package, and the sources in the
[releases](https://github.com/lextudio/android-git/releases). The scripts of this repository have the MIT license.

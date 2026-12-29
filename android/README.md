# Commands for Android

Android has a shell and many commands (`ls`, `grep`, `sed`, `find`, `awk`, `tar` ...). This adds what it lacks, as programs for 64-bit ARM and Android 11 or later:
[git](https://git-scm.com), [curl](https://curl.se), [jq](https://jqlang.org) and [ripgrep](https://github.com/BurntSushi/ripgrep).

- git has no SSH, no Perl (`git send-email`, `git svn`), no Git LFS, no translation and no pager or editor. HTTPS comes from curl with
  [Mbed TLS](https://www.trustedfirmware.org/projects/mbed-tls/): OpenSSL's license does not allow a program that has it and git in one file.
- curl has HTTP, HTTPS, WebSocket, FTP and files, without HTTP/2.
- ripgrep has no PCRE2.

## Files

| Path | Content |
|---|---|
| `lib/arm64-v8a/` | `libgit.so`, `libgit-remote-http.so`, `libgit-sh-i18n--envsubst.so`, `libcurl.so`, `libjq.so` and `librg.so`: programs, not libraries. Android installs only files with such names |
| `git-core/` | git's scripts, for submodules and some merges |

An application may only start programs that were installed with it, so these have to be unpacked at the installation (`android:extractNativeLibs="true"`).
A project for Android that uses the package gets the programs by itself. At its start the application puts into one folder of its own

- the files of `git-core/`, which must be executable,
- links into its `nativeLibraryDir`: `git`, `git-upload-pack`, `git-receive-pack` and `git-upload-archive` to `libgit.so`, `git-remote-http` and `git-remote-https` to
  `libgit-remote-http.so`, `git-sh-i18n--envsubst` to `libgit-sh-i18n--envsubst.so`, `curl` to `libcurl.so`, `jq` to `libjq.so` and `rg` to `librg.so`. That folder has
  another name after each installation,

and sets for every program

| Variable | Value |
|---|---|
| `PATH` | the folder before the others |
| `GIT_EXEC_PATH` | the folder |
| `GIT_SSL_CAINFO`, `CURL_CA_BUNDLE` | one file with the certificates in `/apex/com.android.conscrypt/cacerts`, or before Android 14 `/system/etc/security/cacerts` |
| `GIT_TEMPLATE_DIR` | empty: there are no templates |
| `GIT_CONFIG_NOSYSTEM` | `1` |
| `HOME`, `TMPDIR` | folders that the application may write to |

Hooks run if they are scripts for a shell: the system's shell reads them, as Android does not let an application start them. Other hooks fail.

## Building

`pwsh android/build.ps1` makes `artifacts/android` and says what it needs; CI runs it for each push. `tests/device.sh` checks the programs in an application: run it in that
application, for example in OpenDevelop's terminal.

For another version, move the submodule in `externals/` and change `sources.json`, build, and run the test. No system updates these programs, so security updates matter here.

#!/usr/bin/env pwsh
# Compiles Mbed TLS, curl with it, and git with both, into artifacts/android. ../build.ps1 starts it and says what is needed.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../../common.ps1" android
. "$PSScriptRoot/../tools.ps1"
$work = "$artifacts/work/android/git"
$libraries = "$work/libraries"
$scriptFolder = "$artifacts/android/git-core"
Reset-Folder $work
Reset-Folder $scriptFolder

"> Mbed TLS $($sources.mbedtls)"
$mbedtls = "$work/mbedtls"
Copy-Source 'mbedtls' $mbedtls
Build-WithCMake $mbedtls $libraries '-DENABLE_PROGRAMS=OFF', '-DENABLE_TESTING=OFF', '-DMBEDTLS_FATAL_WARNINGS=OFF', '-DTF_PSA_CRYPTO_FATAL_WARNINGS=OFF'

"> curl $($sources.curl)"
$curl = "$work/curl"
Copy-Source 'curl' $curl
# Its releases are made with a script that writes the version. The repository says that it is in development.
$header = "$curl/include/curl/curlver.h"
$text = [IO.File]::ReadAllText($header)
$date = & git -C "$externals/curl" show -s --format=%cs HEAD
$released = $text.Replace("`"$($sources.curl)-DEV`"", "`"$($sources.curl)`"").Replace('[unreleased]', $date)
if (-not $released.Contains("`"$($sources.curl)`"")) { throw "curl is not $($sources.curl)." }
[IO.File]::WriteAllText($header, $released)
$without = 'CURL_USE_OPENSSL', 'CURL_USE_PKGCONFIG', 'CURL_USE_CMAKECONFIG', 'CURL_USE_LIBPSL', 'CURL_USE_LIBSSH2', 'CURL_BROTLI', 'CURL_ZSTD', 'USE_NGHTTP2', 'USE_LIBIDN2',
    'BUILD_SHARED_LIBS', 'BUILD_TESTING', 'BUILD_EXAMPLES', 'BUILD_LIBCURL_DOCS', 'BUILD_MISC_DOCS', 'ENABLE_CURL_MANUAL'
$disabled = 'LDAP', 'LDAPS', 'RTSP', 'DICT', 'TELNET', 'TFTP', 'POP3', 'IMAP', 'SMTP', 'GOPHER', 'MQTT', 'IPFS'
Build-WithCMake $curl $libraries ($without.ForEach({ "-D$_=OFF" }) + $disabled.ForEach({ "-DCURL_DISABLE_$_=ON" }) + @('-DBUILD_STATIC_LIBS=ON', '-DBUILD_STATIC_CURL=ON',
    '-DCURL_ZLIB=ON', '-DCURL_USE_MBEDTLS=ON', "-DMBEDTLS_INCLUDE_DIR=$libraries/include", "-DMBEDTLS_LIBRARY=$libraries/lib/libmbedtls.a",
    "-DMBEDX509_LIBRARY=$libraries/lib/libmbedx509.a", "-DMBEDCRYPTO_LIBRARY=$libraries/lib/libmbedcrypto.a", '-DCURL_CA_BUNDLE=none', '-DCURL_CA_PATH=none'))
Add-Program "$libraries/bin/curl" 'curl'

"> git $($sources.git)"
$git = "$work/git"
Copy-Source 'git' $git -without 'sha1collisiondetection'  # git has a copy of it.
$env:GIT_VERSION = $sources.git  # Otherwise it asks the repository around it.
$names = 'git', 'git-remote-http', 'git-sh-i18n--envsubst'
$scripts = 'git-merge-octopus', 'git-merge-one-file', 'git-merge-resolve', 'git-sh-i18n', 'git-sh-setup', 'git-submodule'
# Its own SHA-1 finds collisions. SHELL_PATH_CQ_SQ is the shell that git starts; the machine's shell runs the scripts of the build.
Invoke-Quietly make (@('-C', $git, "-j$jobs", 'uname_S=Linux', 'uname_M=aarch64', 'uname_O=Android', "CC=$compiler", "AR=$tools/llvm-ar", 'HOST_CC=cc',
    "CFLAGS=$options -I$libraries/include", "LDFLAGS=-L$libraries/lib $link -pie", 'SHELL_PATH_CQ_SQ="/system/bin/sh"',
    'NO_RUST=1', 'NO_OPENSSL=1', 'NO_GETTEXT=1', 'NO_EXPAT=1', 'NO_PERL=1', 'NO_PYTHON=1', 'NO_TCLTK=1', 'NO_ICONV=1', 'NO_GECOS_IN_PWENT=1', 'NO_REGEX=NeedsStartEnd',
    'CSPRNG_METHOD=arc4random', 'HAVE_SYNC_FILE_RANGE=', 'HAVE_LIBCHARSET_H=', 'NEEDS_LIBRT=', 'PTHREAD_LIBS=', 'DEFAULT_PAGER=cat', 'DEFAULT_EDITOR=:',
    "CURL_CONFIG=$libraries/bin/curl-config", 'CURL_CFLAGS=-DCURL_STATICLIB', 'CURL_LDFLAGS=-lcurl -lmbedtls -lmbedx509 -lmbedcrypto -lz') + $names + $scripts)
foreach ($name in $names) { Add-Program "$git/$name" $name }
foreach ($script in $scripts) {
    [IO.File]::WriteAllText("$scriptFolder/$script", ([IO.File]::ReadAllText("$git/$script") -creplace '\A#!/bin/sh', '#!/system/bin/sh'))
}

Add-License 'git' $sources.git 'GPL-2.0-only' (Get-SourceAddress 'git') @{ 'COPYING' = "$git/COPYING" }
Add-License 'curl' $sources.curl 'curl' (Get-SourceAddress 'curl') @{ 'COPYING' = "$curl/COPYING" }
Add-License 'Mbed TLS' $sources.mbedtls 'Apache-2.0 OR GPL-2.0-or-later' (Get-SourceAddress 'mbedtls') @{ 'LICENSE' = "$mbedtls/LICENSE" }
Add-Component GIT 'https://github.com/git/git' "v$($sources.git)" 'git'
Add-Component GIT 'https://github.com/curl/curl' "curl-$($sources.curl.Replace('.', '_'))" 'curl, git'
Add-Component GIT 'https://github.com/Mbed-TLS/mbedtls' "mbedtls-$($sources.mbedtls)" 'curl, git'

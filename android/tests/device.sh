#!/system/bin/sh
# Checks the programs in an application on a device: run this in the application, for example in its terminal, with the variables of README.md set.
# Works in a folder of its own below TMPDIR and needs the network.
cd "${TMPDIR:?}" && rm -rf command-test && mkdir command-test && cd command-test || exit 1
export HOME=$PWD GIT_TERMINAL_PROMPT=0
failed=0

# check <what> <command...>: the command has to succeed.
check() {
	what=$1; shift
	if said=$("$@" 2>&1); then echo "ok    $what"; else echo "FAIL  $what"; echo "$said" | tail -5; failed=$((failed + 1)); fi
}
# says <what> <text> <command...>: the command has to print the text; its exit code does not matter.
says() {
	what=$1 text=$2; shift 2
	said=$("$@" 2>&1)
	case $said in *"$text"*) echo "ok    $what" ;; *) echo "FAIL  $what"; echo "$said" | tail -5; failed=$((failed + 1)) ;; esac
}

jq --version; rg --version; curl --version; git --version
says "jq reads a field" two sh -c "echo '{\"a\": [\"one\", \"two\"]}' | jq -r .a[1]"
says "jq has regular expressions" b sh -c "echo '\"abc\"' | jq -r '[match(\"b\").string][0]'"
mkdir search && echo needle >search/file.txt && echo needle >search/other.txt && echo other.txt >search/.ignore
says "rg finds a text" "file.txt:1:needle" rg -n needle search
says "rg leaves out what is ignored" none sh -c "rg -l needle search | grep other || echo none"
says "curl gets a page" "HTTP/" curl -sSI https://github.com
says "curl refuses a wrong certificate" "curl: (60)" curl -sSI https://wrong.host.badssl.com
check 'configuration' git config --global user.name Ada
check 'configuration' git config --global user.email ada@example.com
check 'clone with a submodule' git clone --quiet --recurse-submodules https://github.com/lextudio/DotUninstall work
says 'a repository that does not exist' 'could not read Username' git clone https://github.com/lextudio/no-such-repository none
cd work || exit 1
says 'no message of the scripts' 'none' sh -c 'git submodule status 2>&1 >/dev/null | grep . || echo none'
check 'fetch' git fetch --quiet
echo one >>ReadMe.md
says 'stash' 'Saved working directory' git stash
check 'stash pop' git stash pop
git diff >../patch; git checkout --quiet ReadMe.md
check 'apply' git apply --index ../patch
check 'commit' git commit --quiet -m First
says 'commit without a message' 'empty commit message' git commit --allow-empty
check 'tag' git tag -a v9 -m Nine
check 'branch' git switch --quiet -c side HEAD~1
echo z >z.txt; git add z.txt; check 'commit' git commit --quiet -m Side
check 'rebase' git rebase --quiet main
check 'revert' git revert --no-edit HEAD
check 'cherry-pick' git cherry-pick HEAD~1
git switch --quiet -c third HEAD~3; echo t >t.txt; git add t.txt; git commit --quiet -m Third
git switch --quiet -c fourth HEAD~1; echo f >f.txt; git add f.txt; git commit --quiet -m Fourth
check 'merge' git merge --no-edit third
git switch --quiet main; check 'merge of two branches' git merge --no-edit fourth side
says 'log' 'Fourth' git log --graph --oneline -20
check 'worktree' git worktree add --quiet ../tree third
check 'gc' git gc --quiet
check 'fsck' git fsck
check 'a folder as the remote' git clone --quiet --bare . ../bare.git
check 'push to it' git push --quiet ../bare.git v9
mkdir -p .git/hooks
printf '#!/usr/bin/env bash\necho "hook of $(basename "$0")"\n' >.git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
says 'a hook runs' 'hook of pre-commit' git commit --allow-empty -m Hook
printf '#!/bin/sh\nexit 1\n' >.git/hooks/pre-commit
says 'a hook refuses' 'refused' sh -c 'git commit --allow-empty -m No || echo refused'
printf '#!/usr/bin/env node\n' >.git/hooks/pre-commit
says 'a hook for another program fails' 'cannot exec' git commit --allow-empty -m No
cd "$TMPDIR" && rm -rf command-test
echo "$failed failed"
exit $((failed > 0))

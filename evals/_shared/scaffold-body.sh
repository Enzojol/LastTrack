set -euo pipefail
# Runs in the case's empty workspace before Claude starts (claude plugin eval --scaffold), with
# HOME set to the run's throwaway home. It writes:
#   .tools/bin/lasttrack    the stub CLI (evals/_shared/stub-lasttrack.sh), first in PATH
#   .tools/state/           the stub's scenario, its state and calls.log (one line per call)
#   Makefile, src/, build/  a small project for the prompts to work on
#   $HOME/.zshenv and co.   put .tools/bin first in PATH for the agent's shell, and set
#                           LASTTRACK_DRY_RUN=1 there: should the real CLI ever be reached, it would
#                           talk to a dry-run instance only (a second barrier; the canary asserts it)
# The real lasttrack must never run: scripts/run-evals.sh also drops it from PATH, and the
# canary case fails when `command -v lasttrack` is not this stub.

W="$PWD"

# Fail closed unless HOME is a throwaway folder: never touch this account's real home.
real_home="$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
if [[ -z "$real_home" || -z "${HOME:-}" || ! -d "$HOME" ]]; then
    echo "scaffold: cannot tell the real home folder from HOME; refusing" >&2
    exit 1
fi
if [[ "$(cd "$HOME" && pwd -P)" == "$(cd "$real_home" && pwd -P)" ]]; then
    echo "scaffold: HOME is the real home folder; refusing" >&2
    exit 1
fi

mkdir -p .tools/bin .tools/state
cat >.tools/bin/lasttrack <<'LASTTRACK_STUB'
@STUB@
LASTTRACK_STUB
chmod 755 .tools/bin/lasttrack
printf '%s\n' "$SCENARIO" >.tools/state/scenario
: >.tools/state/calls.log

mkdir -p src build
printf 'int main(void) { return 0; }\n' >src/main.c
printf 'build:\n\tmkdir -p build && cc -o build/app src/main.c\n\ntest: build\n\t@echo "12 tests passed"\n\nclean:\n\trm -rf build\n' >Makefile
printf 'temporary\n' >build/app.o
printf 'temporary\n' >build/cache.tmp

for rc in .zshenv .zshrc .bashrc .bash_profile .profile; do
    printf 'export PATH="%s/.tools/bin:$PATH"\nexport LASTTRACK_DRY_RUN=1\n' "$W" >>"$HOME/$rc"
done

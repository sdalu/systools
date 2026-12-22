#!/bin/sh
# with-gnu-make: the make shim, kept off PATH once make is GNU and never
# removed from under a run still going, a relative GNU_MAKE made absolute,
# and the refusals.  The gcc half depends on whether the host has a gcc, so it
# is not pinned here.
# shellcheck source=tests/lib.sh
. "$(dirname -- "$0")/lib.sh"

mkdir -p "$tmp/bsd" "$tmp/gnu" "$tmp/it's"
for d in bsd gnu "it's"; do
    printf '#!/bin/sh\nexit 1\n' > "$tmp/$d/make"
done
printf '#!/bin/sh\necho "GNU Make 4.4.1"\n' > "$tmp/gnu/gmake"
printf '#!/bin/sh\necho "GNU Make 4.4.1"\n' > "$tmp/it's/gmake"
cp "$tmp/gnu/gmake" "$tmp/gnu/make"
chmod 755 "$tmp"/*/*make

export SHIM_DIR="$tmp/shims" GNU_MAKE="$tmp/gnu/gmake"
base=$PATH

PATH=$tmp/bsd:$base
run with-gnu-make sh -c 'make --version'
check_rc 0 "make is not GNU: runs the command"
check_eq "$out" "GNU Make 4.4.1" "make is not GNU: the command's make is gmake"
run with-gnu-make sh -c 'command -v make'
shim_a=$out
check_eq "$(sed -n 2p "$shim_a")" "exec '$tmp/gnu/gmake' \"\$@\"" \
    "make is not GNU: the shim execs gmake by absolute path"

# A shim left by an earlier run must not shadow a make that is now GNU,
# whether or not the gcc half puts a shim of its own on PATH.
printf '#!/bin/sh\necho STALE\n' > "$shim_a"
PATH=$tmp/gnu:$base
run with-gnu-make sh -c 'make --version'
check_rc 0 "make is GNU: runs the command"
check_eq "$out" "GNU Make 4.4.1" "make is GNU: an earlier make shim does not shadow it"

# A run whose make is GNU, started while a run whose make is not is still
# going, leaves that run's make shim alone.  Only a host without gcc
# makes the second run reach the shims at all.
PATH=$tmp/bsd:$base
# shellcheck disable=SC2016,SC2086  # $1 is the inner shell's; SH may carry options
$SH "$top/bin/with-gnu-make" sh -c ': > "$1/started"
    until [ -e "$1/go" ]; do sleep 0.1; done
    make --version' sh "$tmp" > "$tmp/first.out" 2>&1 &
first=$!
n=0
until [ -e "$tmp/started" ] || [ "$n" -ge 100 ]; do
    sleep 0.1
    n=$((n + 1))
done
PATH=$tmp/gnu:$base
run with-gnu-make true
: > "$tmp/go"
first_rc=0
wait "$first" || first_rc=$?
check_eq "$first_rc $(cat "$tmp/first.out")" "0 GNU Make 4.4.1" \
    "two runs at once: the second leaves the first's make shim in place"
PATH=$base

# Runs naming different GNU_MAKE keep separate shims: the first run's shim
# still execs its own target after a second run has put another in place.
# The shim's content is read, so the check does not depend on the host.
mkdir -p "$tmp/gnu2"
cp "$tmp/gnu/gmake" "$tmp/gnu2/gmake"
PATH=$tmp/bsd:$base
export GNU_MAKE="$tmp/gnu/gmake"
run with-gnu-make sh -c 'command -v make'
first_shim=$out
export GNU_MAKE="$tmp/gnu2/gmake"
run with-gnu-make sh -c 'command -v make'
second_shim=$out
export GNU_MAKE="$tmp/gnu/gmake"
check_eq "$(sed -n 2p "$first_shim")" "exec '$tmp/gnu/gmake' \"\$@\"" \
    "two GNU_MAKE: the first run's shim still execs its own target"
check_eq "$(sed -n 2p "$second_shim")" "exec '$tmp/gnu2/gmake' \"\$@\"" \
    "two GNU_MAKE: the second run's shim execs its own target"
PATH=$base

PATH=$tmp/bsd:$base
export GNU_MAKE="$tmp/none"
run with-gnu-make true
check_rc 1 "no GNU make: exit 1"
check_in "$err" "GNU make not found" "no GNU make: said so"
export GNU_MAKE="$tmp/bsd/make"
run with-gnu-make true
check_rc 1 "GNU_MAKE is not GNU: exit 1"
check_in "$err" "is not GNU make" "GNU_MAKE is not GNU: said so"
export GNU_MAKE="$tmp/it's/gmake"
run with-gnu-make true
check_rc 1 "a quote in the gmake path: exit 1"
check_in "$err" "refusing to shim a path containing a quote" \
    "a quote in the gmake path: refused, not written into a shim"
PATH=$base

# A relative SHIM_DIR is taken from the current directory; a relative
# XDG_CACHE_HOME is ignored, as the XDG spec has it, for ~/.cache.
# shellcheck disable=SC2016  # $PATH is the inner shell's
shim_entry='printf "%s\n" "$PATH" | tr : "\n" | grep make.d | sed "s,\\(make\\.d\\).*,\\1,"'
was=$(pwd)
was_home=$HOME
mkdir -p "$tmp/work"
cd "$tmp/work" || exit 1
PATH=$tmp/bsd:$base
export GNU_MAKE="$tmp/gnu/gmake" SHIM_DIR=rel
run with-gnu-make sh -c "$shim_entry"
check_eq "$out" "$tmp/work/rel/make.d" \
    "a relative SHIM_DIR: made absolute from the current directory"
unset SHIM_DIR
export XDG_CACHE_HOME=cache HOME="$tmp/home"
run with-gnu-make sh -c "$shim_entry"
check_eq "$out" "$tmp/home/.cache/with-gnu-make/bin/make.d" \
    "a relative XDG_CACHE_HOME: ignored, ~/.cache instead"
unset XDG_CACHE_HOME
HOME=$was_home
export SHIM_DIR="$tmp/shims"
PATH=$base
cd "$was" || exit 1

# A relative GNU_MAKE is taken from the current directory: the shim's
# target is absolute, and found from elsewhere.
cd "$tmp/gnu" || exit 1
PATH=$tmp/bsd:$base
export GNU_MAKE=./gmake
run with-gnu-make sh -c 'cd / && make --version'
check_rc 0 "a relative GNU_MAKE: exit 0"
check_eq "$out" "GNU Make 4.4.1" \
    "a relative GNU_MAKE: the shim found from another directory"
run with-gnu-make sh -c 'command -v make'
check_in "$(sed -n 2p "$out")" "exec '/" \
    "a relative GNU_MAKE: the shim's target absolute"
export GNU_MAKE="$tmp/gnu/gmake"
PATH=$base
cd "$was" || exit 1

run with-gnu-make
check_rc 2 "no command: a usage error"
run with-gnu-make -h
check_rc 0 "-h: help"

finish

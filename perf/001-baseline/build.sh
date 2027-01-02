#!/bin/bash
# Build the baseline and candidate side by side in $WORK/build. Needs network access: the MPAS
# build downloads physics code and tables. Run or submit it from this directory.
# "build.sh gprof mpip" instead builds the two profiling versions, each in its own copy.
# The candidate is the latest commit, or CAND_COMMIT if set.
set -euo pipefail
here=${SLURM_SUBMIT_DIR:-$(cd "$(dirname "$0")" && pwd)}
source "$here/env.sh"
repo=$(git -C "$here" rev-parse --show-toplevel)
cand_commit=$(git -C "$repo" rev-parse "${CAND_COMMIT:-HEAD}^{commit}")
mkdir -p "$WORK/build"

build() { # name commit profiler(none|gprof|mpip) core...
    local dir="$WORK/build/$1" commit=$2 core
    [ -d "$dir" ] || git clone -q "$repo" "$dir" || return 1
    git -C "$dir" fetch -q origin || return 1
    git -C "$dir" checkout -qf --detach "$commit" || return 1
    # Profiling builds change only this private copy of the Makefile.
    case $3 in
    gprof) # needs -pg at compile and link time
        sed -i -E "s/\"(FFLAGS|CFLAGS|CXXFLAGS|LDFLAGS)_OPT = /&$GPROF_FLAGS /" "$dir/Makefile"
        ;;
    mpip) # cannot see calls made through mpi_f08, so make MPAS use the older mpi module
        sed -i "/mpi_f08_status -eq 0/,/else/s|printf \"1\"|printf \"0\"|" "$dir/Makefile"
        ;;
    esac
    [ "$3" = none ] || ! git -C "$dir" diff --quiet -- Makefile ||
        { echo "ERROR: could not adapt the Makefile for $3"; return 1; }
    for core in "${@:4}"; do
        rm -f "$dir/${core}_model"
        make -C "$dir" -j "$JOBS" "$MAKE_TARGET" CORE="$core" AUTOCLEAN=true ${MAKE_OPTS:-} || return 1
        [ -x "$dir/${core}_model" ] || return 1
    done
}

if [ $# -gt 0 ]; then
    for kind in "$@"; do
        case $kind in gprof|mpip) ;; *) echo "usage: build.sh [gprof] [mpip]" >&2; exit 1 ;; esac
        build "$kind" "$cand_commit" "$kind" atmosphere > "$WORK/build/$kind.log" 2>&1 ||
            { echo "$kind build FAILED, see $WORK/build/$kind.log"; exit 1; }
        echo "built $kind version of $cand_commit"
    done
    exit
fi

build base "$BASE_COMMIT" none init_atmosphere atmosphere > "$WORK/build/base.log" 2>&1 & p1=$!
build cand "$cand_commit" none atmosphere > "$WORK/build/cand.log" 2>&1 & p2=$!
status=0
wait $p1 || { echo "baseline build FAILED, see $WORK/build/base.log"; status=1; }
wait $p2 || { echo "candidate build FAILED, see $WORK/build/cand.log"; status=1; }
[ $status -eq 0 ] && echo "built baseline $BASE_COMMIT and candidate $cand_commit"
exit $status

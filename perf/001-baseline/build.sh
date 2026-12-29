#!/bin/bash
# Build the baseline and candidate side by side in $WORK/build. Needs network access: the MPAS
# build downloads physics code and tables. Run or submit it from this directory.
set -euo pipefail
here=${SLURM_SUBMIT_DIR:-$(cd "$(dirname "$0")" && pwd)}
source "$here/env.sh"
repo=$(git -C "$here" rev-parse --show-toplevel)
cand_commit=$(git -C "$repo" rev-parse HEAD)
mkdir -p "$WORK/build"

build() { # name commit core...
    local dir="$WORK/build/$1" commit=$2 core
    [ -d "$dir" ] || git clone -q "$repo" "$dir"
    git -C "$dir" fetch -q origin
    git -C "$dir" checkout -q --detach "$commit"
    for core in "${@:3}"; do
        make -C "$dir" -j "$JOBS" "$MAKE_TARGET" CORE="$core" AUTOCLEAN=true ${MAKE_OPTS:-}
        [ -x "$dir/${core}_model" ] || return 1
    done
}

build base "$BASE_COMMIT" init_atmosphere atmosphere > "$WORK/build/base.log" 2>&1 & p1=$!
build cand "$cand_commit" atmosphere > "$WORK/build/cand.log" 2>&1 & p2=$!
status=0
wait $p1 || { echo "baseline build FAILED, see $WORK/build/base.log"; status=1; }
wait $p2 || { echo "candidate build FAILED, see $WORK/build/cand.log"; status=1; }
[ $status -eq 0 ] && echo "built baseline $BASE_COMMIT and candidate $cand_commit"
exit $status

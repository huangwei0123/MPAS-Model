# Settings for baseline 1. Replace every TODO, or export the variable before running a script.
# Do not commit your real account name or paths: the fork is public.

if command -v module >/dev/null 2>&1; then
    : # TODO: module load <compiler>/<version> <mpi>/<version> <pnetcdf>/<version>
fi

export PNETCDF="${PNETCDF:-TODO}"             # PnetCDF install prefix
export WORK="${WORK:-TODO}"                   # scratch directory for builds and runs
export MESH_DIR="${MESH_DIR:-TODO}"           # holds $MESH.grid.nc and $MESH.graph.info
export MESH="${MESH:-x1.40962}"               # 120 km
export DT="${DT:-720}"                        # model time step, seconds
export MAKE_TARGET="${MAKE_TARGET:-intel}"    # target in the top-level Makefile
export JOBS="${JOBS:-8}"                      # make jobs per build; two builds run at once
export RANKS="${RANKS:-192}"
export RANKS_ALT="${RANKS_ALT:-96}"           # second rank count, for the decomposition check
export LAUNCH="${LAUNCH:-srun -n}"            # followed by the rank count
export PYTHON="${PYTHON:-python3}"            # needs numpy and netCDF4
export GPMETIS="${GPMETIS:-gpmetis}"          # used if a partition file is missing
export BASE_COMMIT="${BASE_COMMIT:-f34984b2c}"
export GPROF_FLAGS="${GPROF_FLAGS:--pg}"         # added to compile and link flags of the gprof build
export MPIP_LIB="${MPIP_LIB:-}"               # full path of libmpiP.so, for job_profile.sh
export REPEATS="${REPEATS:-5}"                 # timing runs, for job_profile.sh
export PROFILE_HOURS="${PROFILE_HOURS:-24}"   # simulated hours per profiling run, two digits

# Initial conditions. Empty: create the idealized baroclinic wave (dynamics only, no input data needed).
# Set it to a real-data init file to run the mesoscale_reference physics suite.
export INIT_FILE="${INIT_FILE:-}"
export START_TIME="${START_TIME:-2010-10-23_00:00:00}"   # must match INIT_FILE

# The compiler wrappers must call the compilers that MAKE_TARGET expects.
if [ "$MAKE_TARGET" = intel ]; then
    export I_MPI_F90=ifx I_MPI_FC=ifx I_MPI_CC=icx I_MPI_CXX=icpx
    export OMPI_FC=ifx OMPI_CC=icx OMPI_CXX=icpx
fi

for v in PNETCDF WORK MESH_DIR; do
    if [ "${!v}" = TODO ]; then
        echo "ERROR: set $v in env.sh" >&2
        exit 1
    fi
done

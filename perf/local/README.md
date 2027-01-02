# Run MPAS-Atmosphere on a PC

How to build and run MPAS on a Windows PC with WSL (or any Linux PC), and how to draw the time each MPI rank takes
on the globe. Type all commands in a WSL terminal.

**This branch, `opt/000-no-halo-timer`, is the starting point for all tests: the original MPAS v8.4.2 (`f34984b2c`) plus the
scripts in `perf`, with no change to the model.** Branch `opt/001-halo-timers` adds the halo-exchange timer. The two use
different directories on the PC, so both can be kept. Communication times come from mpiP, which needs no change to the code.

What a PC is good for: checking that a change builds, runs, and does not alter the results, and trying out the
profiling scripts. What it cannot tell you: how fast MPAS is on Ursa.

You need:

- WSL with Ubuntu, `git`, and Miniconda. No system compiler or MPI is needed.
- About 5 GB of free disk space, and 8 GB of memory.
- Network access for steps 1 to 3. The MPAS build itself also downloads files.

## Part 1: set up, once

### 1. Get the code and the tools

Work in the Linux home directory. Folders under `/mnt/c` are much slower.

```bash
mkdir -p ~/mpas && cd ~/mpas
git clone -b opt/000-no-halo-timer https://github.com/huangwei0123/MPAS-Model.git MPAS-Model-000
cd MPAS-Model-000
conda env create -f perf/local/environment.yml
```

This makes the environment `mpas-model`, with GNU Fortran, Open MPI, PnetCDF, METIS and gprof (1.6 GB).
**In every new terminal, activate it first:**

```bash
conda activate mpas-model
```

### 2. Build the model

MPAS is two programs: one makes the initial conditions, the other makes the forecast.

```bash
cd ~/mpas/MPAS-Model-000
export PNETCDF=$CONDA_PREFIX
make -j4 gnu CORE=init_atmosphere > init_build.log 2>&1
make -j4 gnu CORE=atmosphere AUTOCLEAN=true > atm_build.log 2>&1
ls -l init_atmosphere_model atmosphere_model
```

The first build takes about 1.5 minutes and the second 5 to 12. If a file is missing at the end, look at the last
lines of its log.

### 3. Get a grid

This is the 240 km grid (10,242 cells), a good size for a PC:

```bash
mkdir -p ~/mpas/meshes/x1.10242 && cd ~/mpas/meshes/x1.10242
curl -fLO https://www2.mmm.ucar.edu/projects/mpas/atmosphere_meshes/x1.10242.tar.gz
tar xzf x1.10242.tar.gz
ls
```

You should see `x1.10242.grid.nc`, and files such as `x1.10242.graph.info.part.4`, which say which rank owns each
cell in a 4-rank run.

## Part 2: make a forecast

This runs an idealized storm test (a baroclinic wave). It needs no weather data, and has no physics.

### 4. Set up a run directory

```bash
MPAS=~/mpas/MPAS-Model-000
MESH=~/mpas/meshes/x1.10242
mkdir -p ~/mpas/runs/first && cd ~/mpas/runs/first

cp $MPAS/default_inputs/* .
ln -s $MPAS/src/core_atmosphere/physics/physics_wrf/files/* .
ln -s $MPAS/init_atmosphere_model $MPAS/atmosphere_model .
ln -s $MESH/x1.10242.grid.nc $MESH/x1.10242.graph.info* .

# The default files are for the 120 km grid
sed -i 's/x1\.40962/x1.10242/' namelist.* streams.*
```

### 5. Make the initial conditions

Test case 2 is the baroclinic wave; it uses 26 levels.

```bash
sed -i -e 's/config_init_case = .*/config_init_case = 2/' \
       -e 's/config_nvertlevels = .*/config_nvertlevels = 26/' namelist.init_atmosphere
mpiexec -n 4 ./init_atmosphere_model
ls -l x1.10242.init.nc
```

### 6. Run a one-day forecast

```bash
sed -i -e 's/config_dt = .*/config_dt = 1200.0/' \
       -e "s/config_run_duration = .*/config_run_duration = '1_00:00:00'/" \
       -e "s/config_physics_suite = .*/config_physics_suite = 'none'/" namelist.atmosphere
mpiexec -n 4 ./atmosphere_model
```

This took about 1 minute on a 4-core laptop. The note about `IEEE_UNDERFLOW_FLAG` at the end is harmless.

### 7. Check it

```bash
tail -n 8 log.atmosphere.0000.out
ls -l history.*.nc diag.*.nc
```

The log should end with no errors, no critical errors, and `Logging complete`. Just above that is a table of where the
time went. `history` files hold the full model state every 6 hours, `diag` files selected fields every 3 hours.

### Change the run

| To change | Edit |
|---|---|
| Length of the forecast | `config_run_duration` in `namelist.atmosphere` (`'1_00:00:00'` is 1 day) |
| How often files are written | `output_interval` in `streams.atmosphere` |
| Number of ranks | `mpiexec -n N`. A file `x1.10242.graph.info.part.N` must exist; if not, make it with `gpmetis -minconn -contig -niter=200 x1.10242.graph.info N` |
| Grid | Download another, replace its name in the namelist and streams files, and set `config_dt` to at most 6 seconds per km of grid spacing (720 for 120 km) |

Use at most one rank per core, or timings mean little. `lscpu` shows the cores; `nproc` counts hardware threads, which
is often twice as many. `mpiexec` refuses more ranks than cores unless you add `--use-hwthread-cpus`.

## Part 3: profile it, and draw the result on the globe

The scripts in `perf/001-baseline` also run on a PC. They need special builds of MPAS, and the mpiP library.

### 8. Build mpiP, once

```bash
conda activate mpas-model
cd ~/mpas && git clone https://github.com/LLNL/mpiP.git && cd mpiP
./configure CC=mpicc FC=mpif90 F77=mpif90 CPPFLAGS=-I$CONDA_PREFIX/include \
    LDFLAGS="-L$CONDA_PREFIX/lib -Wl,-rpath,$CONDA_PREFIX/lib" --disable-mpi-partitioned
make shared
ls -l libmpiP.so
```

### 9. Build the profiling versions, once per code version

`build.sh` builds commits, not files you have changed but not committed. Close other large programs first.

```bash
cd ~/mpas/MPAS-Model-000
source perf/local/env_pc.sh
bash perf/001-baseline/build.sh
bash perf/001-baseline/build.sh gprof mpip
```

The first command took 6 minutes and the second 7. `build.sh` makes two versions at the same time.

### 10. Run the profile

```bash
bash perf/001-baseline/job_profile.sh
```

This takes about 5 minutes; keep the PC from going to sleep, which spoils the times. It ends with `Bring back:` and the name of the results directory. `env_pc.sh` lists
the settings; set them before sourcing it, for example `export RANKS=8`.

### 11. Turn the results into one value per rank

This uses the `mpas-utils` repository. Put the directory from step 10 in place of
`RESULTS_DIR`, and your copy of `mpas-utils` in place of `MPAS_UTILS`:

```bash
python MPAS_UTILS/make_rank_profile.py RESULTS_DIR -o rank_profile.nc
```

It prints the lowest, average and highest value of every variable, and which rank was highest.

### 12. Look at it in StarViewer

1. In `starviewer/yamlfiles/rankprofile-config.yaml`, set `static:` to the grid file of the run, and `data:` to
   `rank_profile.nc`. Use full paths.
2. In the `starviewer` directory, run `./runmpasgrid -m rankprofile`.
3. In the control panel, pick a variable under **2D Vars**, and tick **ColorBar**. Tick **Flat** for a map of the
   whole world. `pic` colors the ranks by group instead.

| Variable | Meaning |
|---|---|
| `compute_seconds` | Time outside MPI. High means a slow rank |
| `mpi_seconds`, `mpi_percent` | Time in MPI, including waiting. Often high where computing is low, because fast ranks wait for slow ones |
| `compute_ms_per_cell` | Separates "slow because of more cells" from "slow because of costly cells" |
| `gprof_...` | Time in one routine, for the hottest routines |
| `..._ratio` | Any of these divided by the average over ranks: 1.2 is 20% above average |

Before trusting a hot spot:

- The color scale always runs from the lowest to the highest rank, so a 1% difference looks dramatic. Read the
  numbers on the color bar.
- gprof samples 100 times a second, so a routine with 0.2 s on a rank is only 20 samples. Use a longer run
  (`PROFILE_HOURS`) before comparing small routines.
- The idealized case has no physics, which is where geographic hot spots mostly come from. Use real-data initial
  conditions (`INIT_FILE` and `START_TIME`) for the real study.
- Use the map of a PC run only to test the tools.

## Part 4: compare 1, 2 and 4 CPUs

Do steps 8 and 9 first. Then make one profile for each number of ranks, **one after the other**: runs at the same time
would slow each other down. Close other programs, plug the PC in, and keep it from going to sleep.

```bash
conda activate mpas-model
cd ~/mpas/MPAS-Model-000
for n in 1 2 4; do
    ( export RANKS=$n
      source perf/local/env_pc.sh
      bash perf/001-baseline/job_profile.sh > ~/mpas/profile_000/scale_$n.log 2>&1 )
    tail -n 1 ~/mpas/profile_000/scale_$n.log
done
```

The three took about 15 minutes in all. Each run prints its results directory, which is under `~/mpas/profile_000/runs`. The parentheses matter:
they keep the settings of one run from carrying over to the next.

To compare with another branch, run both close together, on the same day: this PC was up to 20% slower on another day.

Then draw the three plots, with your copy of `mpas-utils` in place of `MPAS_UTILS`:

```bash
conda activate mpas-utils
python MPAS_UTILS/plot_scaling.py $(sed -n 's/^Bring back: //p' ~/mpas/profile_000/scale_[124].log) -o ~/mpas/scaling_000.png
```

It shows computing time, communication time, and both together, and prints the numbers with the speedups. The times are
averages over the ranks for the whole program, from mpiP. Communication includes waiting for other ranks.

## If something goes wrong

| Message | Cause |
|---|---|
| `mpif90: command not found` | The environment is not active: `conda activate mpas-model` |
| `There are not enough slots available` | More ranks than cores. Use fewer, or add `--use-hwthread-cpus` |
| `Could not resolve host` | No network. Try again later; in WSL, `wsl --shutdown` in a Windows terminal and reopening can help |
| The model stops at once | Read `log.atmosphere.0000.out`, and any `log.atmosphere.*.err` file |
| Cannot open the `graph.info.part` file | There is none for that number of ranks; see "Change the run" |
| A build stops with `Killed` | Out of memory. Use `make -j2`, or `export JOBS=2` before `source perf/local/env_pc.sh` |

## Tested

January 1, 2027, on a 4-core AMD laptop with 8 GB of memory: WSL Ubuntu, GNU Fortran 16.2, Open MPI 5.0.11, 240 km
grid, idealized case. Not tested on a PC: real-data initial conditions with physics, grids finer than 240 km, and GPUs.

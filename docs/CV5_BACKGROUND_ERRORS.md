# SWRF500M CV5 background-error generation

The radar analysis currently cannot use direct reflectivity assimilation with the
generic CV3 background-error file. WRFDA 4.7.1 resets cloud control variables
off for CV3, while direct reflectivity option 1 requires cloud control variables.
This repository therefore builds the official WRFDA GEN_BE v3 utility and the
official CV5 combiner, but does **not** automatically switch operational runs
to CV5.

## Required training data

Prepare a curated text file containing full paths to WRF output files from
multiple forecasts. For NMC statistics, the forecast pairs must be valid at the
same times but initialized at different times (for example, a 24-hour forecast
and a 12-hour forecast verifying at the same time). Do not use unrelated
consecutive output frames as if they were independent NMC forecast pairs.

All files must have matching WRF domain dimensions, vertical levels, map
projection, grid spacing, and compatible physics. SWRF500M's storm-centered
mobile grid makes this particularly important: a CV5 file generated for a
different grid/domain is not automatically valid for the current analysis.
A 500 m grid with a different center but identical projection, dimensions,
spacing, vertical coordinate, and physics still needs careful validation.

## Build and run

The Docker image builds:
- `/opt/WRFDA/gen_be_cv5/gen_be_v3.exe`
- `/opt/WRFDA/gen_be_cv5/combine_be_cv5.exe`

Mount or otherwise make the training WRF files and list available in the
container, then run:

```bash
scripts/run_gen_be_cv5.sh /path/to/wrfout-list.txt /path/to/cv5-output
```

The script creates `cv5-output/be.dat` plus intermediate statistics and logs.
Inspect the logs and validate the output against the exact analysis domain
before enabling it in production.

## Intended WRFDA settings after validation

```fortran
&wrfvar4
 use_radarobs = .true.,
 use_radar_rv = .true.,
 use_radar_rf = .true.,
 radar_rf_opt = 1,
/
&wrfvar7
 cv_options = 5,
 cloud_cv_options = 1,
/
```

Do not copy CV3 statistics into the CV5 location, rename a CV3 file, or enable
CV5 until a valid CV5 `be.dat` has been generated and tested.

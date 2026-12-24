# WRF + WPS for the forecast workflow: gfortran + OpenMPI (dmpar), Ubuntu 22.04.
FROM ubuntu:22.04

ARG WRF_VERSION=4.7.1
ARG WPS_VERSION=4.7.0
ARG CM1_VERSION=21.1
ARG BUILD_JOBS=4

ENV DEBIAN_FRONTEND=noninteractive TZ=UTC

RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential gfortran csh tcsh m4 perl file curl git ca-certificates tzdata \
      libnetcdf-dev libnetcdff-dev netcdf-bin \
      libopenmpi-dev openmpi-bin liblapack-dev libblas-dev \
      python3 python3-pip python3-numpy python3-matplotlib python3-netcdf4 software-properties-common \
 && rm -rf /var/lib/apt/lists/*

# RadarX 0.6 wheels target CPython 3.12. Obtain an isolated, portable
# Python 3.12 with uv instead of adding the Deadsnakes PPA (whose signing-key
# import is unreliable in container builds). Keep radar dependencies separate
# from Ubuntu's system Python used by WRF utilities.
RUN set -eux; \
    curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh; \
    export UV_PYTHON_INSTALL_DIR=/opt/uv-python; \
    uv python install 3.12; \
    uv venv --python 3.12 /opt/radar-venv; \
    uv pip install --python /opt/radar-venv/bin/python pip

# Ubuntu keeps netCDF in multiarch dirs; WRF/WPS expect $NETCDF/{include,lib}.
RUN mkdir -p /opt/netcdf \
 && ln -s /usr/include /opt/netcdf/include \
 && ln -s /usr/lib/x86_64-linux-gnu /opt/netcdf/lib

# NETCDF_classic=1 avoids linking against Debian's renamed libhdf5_serial.
ENV NETCDF=/opt/netcdf \
    NETCDF_classic=1 \
    WRFIO_NCD_LARGE_FILE_SUPPORT=1 \
    WRF_EM_CORE=1 \
    WRF_NMM_CORE=0

COPY scripts/patch_wrf.py /tmp/patch_wrf.py

# One RUN for WRF + WPS so the object files can be deleted in the same layer.
#   WRF configure: 34 = gfortran/gcc dmpar, then 1 = basic nesting
#   WPS configure: 1  = gfortran serial (with GRIB2); --build-grib2-libs compiles the
#                       zlib/libpng/JasPer sources bundled in WPS/external (Ubuntu 22.04
#                       has no libjasper-dev package)
RUN set -eux; \
    mkdir /opt/WRF; \
    curl -fsSL "https://github.com/wrf-model/WRF/releases/download/v${WRF_VERSION}/v${WRF_VERSION}.tar.gz" \
      | tar -xz --strip-components=1 -C /opt/WRF; \
    cd /opt/WRF; \
    python3 /tmp/patch_wrf.py /opt/WRF; \
    printf '34\n1\n' | ./configure > configure.log 2>&1 || { cat configure.log; exit 1; }; \
    grep -Eq '^DMPARALLEL[[:space:]]*=[[:space:]]*1' configure.wrf; \
    grep -Eq '^SFC[[:space:]]*=[[:space:]]*gfortran' configure.wrf; \
    ./compile em_real > compile.log 2>&1 || { tail -n 180 compile.log; exit 1; }; \
    test -x main/wrf.exe -a -x main/real.exe || { tail -n 80 compile.log; exit 1; }; \
    git clone --depth 1 --branch "v${WPS_VERSION}" https://github.com/wrf-model/WPS.git /opt/WPS; \
    cd /opt/WPS; \
    printf '1\n' | ./configure --build-grib2-libs > configure.log 2>&1 || { cat configure.log; exit 1; }; \
    grep -q 'INTERNAL_GRIB2_PATH' configure.wps; \
    ./compile > compile.log 2>&1 || true; \
    test -x geogrid.exe -a -x ungrib.exe -a -x metgrid.exe || { tail -n 80 compile.log; exit 1; }; \
    find /opt/WRF /opt/WPS \( -name '*.o' -o -name '*.a' -o -name '*.mod' \) -delete; \
    rm -rf /opt/WRF/test /opt/WRF/doc /opt/WPS/.git

COPY requirements-radar.txt /tmp/requirements-radar.txt

# Build the matching WRFDA 4.7.1 radial-velocity assimilation executable.
# Keep it in a separate source tree so the operational WRF model build remains unchanged.
RUN set -eux; \
    git clone --depth 1 --branch "v${WRF_VERSION}" https://github.com/wrf-model/WRF.git /opt/WRFDA; \
    cd /opt/WRFDA; \
    printf '34\n1\n' | ./configure wrfda > configure-wrfda.log 2>&1 || { cat configure-wrfda.log; exit 1; }; \
    grep -q 'DA_CORE=1' configure.wrf; \
    duplicate="var/da/da_minimisation/da_residual.inc"; \
    if [ -f "$duplicate" ]; then test ! -s "$duplicate" || { echo "Unexpected non-empty $duplicate"; exit 1; }; rm "$duplicate"; fi; \
    ./compile -j "${BUILD_JOBS}" all_wrfvar > compile-wrfda.log 2>&1 || { tail -n 100 compile-wrfda.log; exit 1; }; \
    test -x var/build/da_wrfvar.exe; \
    test -x var/build/da_update_bc.exe; \
    test -s /opt/WRFDA/var/run/be.dat.cv5; \
    sed -i 's|$(NETCDF)/lib -lnetcdff -lnetcdf|$(NETCDF)/lib -lnetcdff -lnetcdf -llapack -lblas|' var/gen_be_v3/makefile; \
    make -C var/gen_be_v3 > gen-be-build.log 2>&1 || { tail -n 100 gen-be-build.log; exit 1; }; \
    test -x var/gen_be_v3/gen_be_v3.exe; \
    gfortran -O2 -fconvert=big-endian -o var/gen_be_v3/combine_be_cv5.exe var/gen_be_v3/util/combine_be_cv5.f90; \
    test -x var/gen_be_v3/combine_be_cv5.exe; \
    mkdir -p /opt/WRFDA/gen_be_cv5; \
    cp var/gen_be_v3/gen_be_v3.exe var/gen_be_v3/combine_be_cv5.exe /opt/WRFDA/gen_be_cv5/; \
    cp var/gen_be_v3/README.gen_be_v3 /opt/WRFDA/gen_be_cv5/; \
    cp var/gen_be_v3/util/combine_be_cv5.f90 /opt/WRFDA/gen_be_cv5/; \

    /opt/radar-venv/bin/python -m pip install --upgrade pip; \
    /opt/radar-venv/bin/python -m pip install --no-cache-dir -r /tmp/requirements-radar.txt; \
    /opt/radar-venv/bin/python -c 'import radarx, xradar, xarray, netCDF4; print("Radar stack OK", xarray.__version__)'; \
    find /opt/WRFDA \( -name '*.o' -o -name '*.a' -o -name '*.mod' \) -delete; \
    rm -rf /opt/WRFDA/test /opt/WRFDA/doc /opt/WRFDA/.git

# Build NCAR CM1 alongside WRF during the transition. Keep WRF available until
# the CM1 initialization/boundary-condition converter and forecast driver are validated.
RUN set -eux; \
    git clone --depth 1 --branch "${CM1_VERSION}" https://github.com/NCAR/CM1.git /opt/CM1-src; \
    cd /opt/CM1-src/src; \
    make clean; \
    make -j"${BUILD_JOBS}" FC=mpif90 USE_MPI=true USE_NETCDF=true NETCDFBASE=/opt/netcdf; \
    test -x /opt/CM1-src/run/cm1.exe; \
    mkdir -p /opt/CM1/bin /opt/CM1/share; \
    install -m 0755 /opt/CM1-src/run/cm1.exe /opt/CM1/bin/cm1.exe; \
    cp /opt/CM1-src/run/LANDUSE.TBL /opt/CM1/share/; \
    cp /opt/CM1-src/run/namelist.input /opt/CM1/share/namelist.input.example; \
    ldd /opt/CM1/bin/cm1.exe; \
    /usr/bin/file /opt/CM1/bin/cm1.exe; \
    rm -rf /opt/CM1-src/.git /opt/CM1-src/src/*.o /opt/CM1-src/src/*.f90 /opt/CM1-src/src/*.mod

# mpirun as root inside a container; no ptrace for CMA; allow np > detected slots.
ENV OMPI_ALLOW_RUN_AS_ROOT=1 \
    OMPI_ALLOW_RUN_AS_ROOT_CONFIRM=1 \
    OMPI_MCA_btl_vader_single_copy_mechanism=none \
    OMPI_MCA_rmaps_base_oversubscribe=1 \
    OMP_NUM_THREADS=1

WORKDIR /work

FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential gfortran git ca-certificates libnetcdf-dev libnetcdff-dev \
      libopenmpi-dev openmpi-bin python3 python3-numpy python3-matplotlib python3-netcdf4 python3-grib \
 && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch 21.1 https://github.com/NCAR/CM1.git /opt/CM1-src \
 && make -C /opt/CM1-src/src -j4 FC=gfortran USE_MPI=true USE_NETCDF=true NETCDFBASE=/usr OUTPUTLIB="-lnetcdff -lnetcdf" \
 && install -D -m 0755 /opt/CM1-src/run/cm1.exe /opt/CM1/bin/cm1.exe \
 && rm -rf /opt/CM1-src
ENV OMPI_ALLOW_RUN_AS_ROOT=1 OMPI_ALLOW_RUN_AS_ROOT_CONFIRM=1 \
    OMPI_MCA_btl_vader_single_copy_mechanism=none OMPI_MCA_rmaps_base_oversubscribe=1 OMP_NUM_THREADS=1
WORKDIR /work

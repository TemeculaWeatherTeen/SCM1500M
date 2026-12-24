#!/usr/bin/env bash
# Idealized 500 m CM1 storm simulation in the HRRR environment around LAT/LON.
set -euo pipefail
: "${LAT:?LAT is required}" "${LON:?LON is required}"
REPO=${REPO:-/work}
RUN="$REPO/run/cm1"
OUT="$REPO/out"
NX=${NX:-120}            # 120 points x 500 m = 60 km
TIMAX=${TIMAX:-18000.0}  # seconds
NP=${NP:-4}
rm -rf "$RUN" "$OUT"
mkdir -p "$RUN" "$OUT/reflectivity"
cd "$RUN"
# SOUNDING=/path/to/input_sounding skips the HRRR download (for tests).
if [[ -n ${SOUNDING:-} ]]; then
  cp "$SOUNDING" input_sounding
  echo '{"cycle":"test","umove":12.5,"vmove":3.0}' > sounding.json
else
  python3 "$REPO/scripts/hrrr_sounding.py" --lat "$LAT" --lon "$LON"
fi
val() { python3 -c 'import json,sys; print(json.load(open("sounding.json"))[sys.argv[1]])' "$1"; }
CYCLE=$(val cycle)
sed -e "s/@NX@/$NX/g" -e "s/@TIMAX@/$TIMAX/" -e "s/@UMOVE@/$(val umove)/" -e "s/@VMOVE@/$(val vmove)/" \
    -e "s/@LAT@/$LAT/" -e "s/@LON@/$LON/" "$REPO/config/namelist.input.template" > namelist.input
mpirun -np "$NP" "${CM1_EXE:-/opt/CM1/bin/cm1.exe}" > cm1.log 2>&1 || { tail -n 60 cm1.log; exit 1; }
grep -q "Program terminated normally" cm1.log || { tail -n 60 cm1.log; exit 1; }
cp cm1out_[0-9]*.nc input_sounding sounding.json namelist.input "$OUT/"
python3 "$REPO/scripts/plot_reflectivity.py" cm1out_[0-9]*.nc --out "$OUT/reflectivity" --cycle "$CYCLE" --lat "$LAT" --lon "$LON" \
  --umove "$(val umove)" --vmove "$(val vmove)"
printf '{"model":"CM1 21.1","type":"idealized (HRRR sounding + warm bubble)","hrrr_cycle":"%s","center_lat":%s,"center_lon":%s,"grid_spacing_m":500,"nx":%s}\n' \
  "$CYCLE" "$LAT" "$LON" "$NX" > "$OUT/run_metadata.json"

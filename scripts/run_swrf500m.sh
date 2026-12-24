#!/usr/bin/env bash
# Build a mobile 500 m WRF domain around a supplied center, initialise from HRRR,
# integrate five hours, and publish composite reflectivity frames.
set -euo pipefail
REPO=/work
source "$REPO/scripts/lib.sh"
LAT=${LAT:?LAT is required}
LON=${LON:?LON is required}
HALF_WIDTH_MI=${HALF_WIDTH_MI:-10}
DX=500
WIDTH_M=$(awk -v r="$HALF_WIDTH_MI" 'BEGIN {printf "%.0f", 2*r*1609.344}')
E_WE=$(awk -v w="$WIDTH_M" -v dx="$DX" 'BEGIN {n=int(w/dx+0.5)+1; print (n<11 ? 11 : n)}')
E_SN=$E_WE
E_VERT=45
TIME_STEP=3
REF_LAT=$LAT
REF_LON=$LON
TRUELAT1=32.0
TRUELAT2=36.0
BC_INTERVAL_S=3600
RUN_HOURS=5
HISTORY_INTERVAL=5
SF_SURFACE_PHYSICS=2
NUM_SOIL_LAYERS=4
SF_URBAN_PHYSICS=0
GEOG_PATH=/geog
NUM_METGRID_LEVELS=0
NUM_METGRID_SOIL_LEVELS=0
export LAT LON HALF_WIDTH_MI DX WIDTH_M E_WE E_SN E_VERT TIME_STEP REF_LAT REF_LON
export TRUELAT1 TRUELAT2 BC_INTERVAL_S RUN_HOURS HISTORY_INTERVAL
export SF_SURFACE_PHYSICS NUM_SOIL_LAYERS SF_URBAN_PHYSICS GEOG_PATH

[[ -d "$GEOG_PATH/topo_gmted2010_30s" ]] || die "WPS_GEOG data missing at $GEOG_PATH"
[[ $HALF_WIDTH_MI =~ ^[0-9]+([.][0-9]+)?$ ]] || die "Invalid square half-width"
awk -v r="$HALF_WIDTH_MI" 'BEGIN {exit !(r>=2.5 && r<=20)}' || die "Square half-width must be 2.5-20 miles"

RUN="$REPO/run"
OUT="$REPO/out"
rm -rf "$RUN" "$OUT"
mkdir -p "$RUN/wps/geogrid" "$RUN/wps/metgrid" "$RUN/wrf" "$OUT/reflectivity" "$OUT/logs"

# Select the newest 3-hour HRRR cycle with all six required native forecast files.
pick_hrrr_cycle() {
  local now_hour base_hour base_day base_epoch off c day hh f url
  now_hour=$(date -u +%H)
  base_hour=$((10#$now_hour / 3 * 3))
  base_day=$(date -u +%Y%m%d)
  base_epoch=$(date -u -d "${base_day} ${base_hour}:00:00" +%s)
  for off in 0 1 2 3 4 5 6 7; do
    c=$(date -u -d "@$((base_epoch-off*10800))" +%Y%m%d%H)
    day=${c:0:8}; hh=${c:8:2}
    for f in 0 1 2 3 4 5; do
      url="https://noaa-hrrr-bdp-pds.s3.amazonaws.com/hrrr.$day/conus/hrrr.t${hh}z.wrfnatf$(printf '%02d' "$f").grib2"
      curl -fsSI --max-time 20 "$url" >/dev/null 2>&1 || break
      [[ $f == 5 ]] && { echo "$c"; return 0; }
    done
  done
  return 1
}
CYCLE=$(pick_hrrr_cycle) || die "No recent HRRR cycle has all native f00-f05 files available"
export CYCLE
CYC_EPOCH=$(date -u -d "${CYCLE:0:4}-${CYCLE:4:2}-${CYCLE:6:2} ${CYCLE:8:2}:00:00" +%s)
END_EPOCH=$((CYC_EPOCH+5*3600))
echo "SWRF500M center=$LAT,$LON domain=$E_WE x $E_SN dx=$DX cycle=$CYCLE"

# Generate terrain/land-use static fields for this run's center.
cd "$RUN/wps"
cp /opt/WPS/geogrid/GEOGRID.TBL.ARW geogrid/GEOGRID.TBL
cp /opt/WPS/metgrid/METGRID.TBL.ARW metgrid/METGRID.TBL
cp /opt/WPS/metgrid/gribmap.txt metgrid/ 2>/dev/null || true
START_DATE=$(date -u -d "@$CYC_EPOCH" +%Y-%m-%d_%H:%M:%S)
END_DATE=$(date -u -d "@$END_EPOCH" +%Y-%m-%d_%H:%M:%S)
render "$REPO/config/namelist.wps.template" namelist.wps
/opt/WPS/geogrid.exe > geogrid.log 2>&1 || { tail -n 80 geogrid.log; die "geogrid failed"; }
grep -q "Successful completion of geogrid" geogrid.log || die "geogrid did not complete"
cp geo_em.d01.nc "$RUN/geo_em.d01.nc"

ln -sf /opt/WPS/ungrib/Variable_Tables/Vtable.raphrrr Vtable
for fhr in 0 1 2 3 4 5; do
  valid=$(date -u -d "@$((CYC_EPOCH+fhr*3600))" +%Y-%m-%d_%H:%M:%S)
  START_DATE=$valid; END_DATE=$valid
  render "$REPO/config/namelist.wps.template" namelist.wps
  printf -v ff "%02d" "$fhr"
  url="https://noaa-hrrr-bdp-pds.s3.amazonaws.com/hrrr.${CYCLE:0:8}/conus/hrrr.t${CYCLE:8:2}z.wrfnatf${ff}.grib2"
  echo "== WPS f$ff $valid"
  curl -fsS --retry 4 --retry-delay 5 --retry-connrefused -o GRIBFILE.AAA "$url"
  add_soil "$CYCLE" "$fhr" GRIBFILE.AAA
  /opt/WPS/ungrib.exe > "ungrib_f$ff.log" 2>&1 || { tail -n 60 "ungrib_f$ff.log"; die "ungrib failed f$ff"; }
  grep -q "Successful completion of ungrib" "ungrib_f$ff.log" || die "ungrib incomplete f$ff"
  /opt/WPS/metgrid.exe > "metgrid_f$ff.log" 2>&1 || { tail -n 60 "metgrid_f$ff.log"; die "metgrid failed f$ff"; }
  grep -q "Successful completion of metgrid" "metgrid_f$ff.log" || die "metgrid incomplete f$ff"
  rm -f GRIBFILE.AAA HRRR:*
done

# real.exe and WRF.
cd "$RUN/wrf"
for f in /opt/WRF/run/*; do b=${f##*/}; [[ $b == namelist.input ]] || ln -sf "$f" .; done
ln -s "$RUN/wps"/met_em.d01.*.nc .
first=$(ls met_em.d01.*.nc | head -n1)
hdr=$(ncdump -h "$first")
NUM_METGRID_LEVELS=$(awk 'tolower($1)=="num_metgrid_levels" {print $3; exit}' <<< "$hdr")
NUM_METGRID_SOIL_LEVELS=$(awk 'toupper($1)==":NUM_METGRID_SOIL_LEVELS" {print $3; exit}' <<< "$hdr")
[[ -n $NUM_METGRID_LEVELS && -n $NUM_METGRID_SOIL_LEVELS ]] || die "Could not determine metgrid level counts"
START_YEAR=$(date -u -d "@$CYC_EPOCH" +%Y); START_MONTH=$(date -u -d "@$CYC_EPOCH" +%-m)
START_DAY=$(date -u -d "@$CYC_EPOCH" +%-d); START_HOUR=$(date -u -d "@$CYC_EPOCH" +%-H)
END_YEAR=$(date -u -d "@$END_EPOCH" +%Y); END_MONTH=$(date -u -d "@$END_EPOCH" +%-m)
END_DAY=$(date -u -d "@$END_EPOCH" +%-d); END_HOUR=$(date -u -d "@$END_EPOCH" +%-H)
render "$REPO/config/namelist.input.template" namelist.input
mpirun -np 1 ./real.exe > real.log 2>&1 || true
grep -q "SUCCESS COMPLETE REAL_EM INIT" rsl.error.0000 || { tail -n 80 rsl.error.0000; die "real.exe failed"; }

# Assimilate nearby NEXRAD Level II radial velocity AND reflectivity into
# the HRRR-derived WRF initial state before starting the storm-scale forecast.
echo "== running WRFDA radar assimilation"
export LAT LON CYCLE DX E_WE E_SN E_VERT SF_SURFACE_PHYSICS NUM_SOIL_LAYERS
bash "$REPO/scripts/run_wrfda_radar.sh"

# Preserve concise assimilation diagnostics for the live publisher and artifact.
mkdir -p "$OUT/radar"
cp "$RUN/radar/sites.json" "$OUT/radar/" 2>/dev/null || true
cp "$RUN/radar/input/manifest.json" "$OUT/radar/" 2>/dev/null || true
cp "$RUN/radar/output/ob.radar.report.json" "$OUT/radar/" 2>/dev/null || true
cp "$RUN/radar/wrfda.log" "$OUT/radar/" 2>/dev/null || true
cp "$RUN/radar/update_bc.log" "$OUT/radar/" 2>/dev/null || true

NP=${NP:-4}
mpirun -np "$NP" ./wrf.exe > wrf.log 2>&1 || true
grep -q "SUCCESS COMPLETE WRF" rsl.error.0000 || { tail -n 100 rsl.error.0000; die "wrf.exe failed"; }

cp "$RUN"/wrf/wrfout_d01_* "$OUT/"
python3 "$REPO/scripts/plot_reflectivity.py" "$RUN"/wrf/wrfout_d01_* --out "$OUT/reflectivity" --cycle "$CYCLE" --lat "$LAT" --lon "$LON" --dx "$DX"
cat > "$OUT/run_metadata.json" <<EOF
{
  "cycle_utc": "$CYCLE",
  "center_lat": $LAT,
  "center_lon": $LON,
  "square_half_width_mi": $HALF_WIDTH_MI,
  "domain_width_m": $WIDTH_M,
  "grid_spacing_m": $DX,
  "grid_points": [$E_WE, $E_SN],
  "forecast_hours": 5,
  "location_source": "${SOURCE:-unspecified}",\n  "radar_assimilation": "WRFDA 3DVAR reflectivity and radial velocity",\n  "radar_sites_file": "run/radar/sites.json",
  "mrms_max_dbz": "${MAX_DBZ:-}"
}
EOF
echo "SWRF500M complete. Reflectivity frames: $OUT/reflectivity"

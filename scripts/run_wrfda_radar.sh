#!/usr/bin/env bash
# Run WRFDA radar 3DVAR after real.exe and install the radar-adjusted analysis.
set -euo pipefail
: "${CYCLE:?CYCLE must be YYYYMMDDHH}"
REPO=/work
WRF_DIR="${WRF_DIR:-$REPO/run/wrf}"
RADAR_DIR="${RADAR_DIR:-$REPO/run/radar}"
RADAR_PYTHON=/opt/radar-venv/bin/python
WRFDA_DIR=/opt/WRFDA
die(){ echo "FATAL: $*" >&2; exit 1; }
[[ -x "$RADAR_PYTHON" ]] || die "Radar Python environment is missing"
[[ -x "$WRFDA_DIR/var/build/da_wrfvar.exe" ]] || die "da_wrfvar.exe missing"
[[ -x "$WRFDA_DIR/var/build/da_update_bc.exe" ]] || die "da_update_bc.exe missing; rebuild image"
mkdir -p "$RADAR_DIR/input" "$RADAR_DIR/output" "$RADAR_DIR/work"
publish_diagnostics() {
  local dest="$REPO/out/radar"
  mkdir -p "$dest"
  for file in "$RADAR_DIR/sites.json" "$RADAR_DIR/input/manifest.json" \
      "$RADAR_DIR/output/ob.radar.report.json" "$RADAR_DIR/wrfda.log" \
      "$RADAR_DIR/update_bc.log" "$RADAR_DIR/rsl.out.0000" "$RADAR_DIR/rsl.error.0000"; do
    [[ ! -s "$file" ]] || cp "$file" "$dest/"
  done
}
trap publish_diagnostics EXIT
cd "$RADAR_DIR"
echo "== selecting nearby WSR-88D sites for $LAT,$LON"
python3 "$REPO/scripts/select_radar_sites.py" --lat "$LAT" --lon "$LON" --count 4 --max-range-km 230 --output "$RADAR_DIR/sites.json"
mapfile -t SITES < <(python3 -c 'import json,sys; print("\n".join(x["site"] for x in json.load(open(sys.argv[1]))["selected"]))' "$RADAR_DIR/sites.json")
echo "== downloading NEXRAD Level II: ${SITES[*]}"
"$RADAR_PYTHON" "$REPO/scripts/download_radar.py" --cycle "$CYCLE" --window-minutes 20 --sites "${SITES[@]}" --out "$RADAR_DIR/input"
echo "== creating WRFDA ob.radar from Level II volumes"
"$RADAR_PYTHON" "$REPO/scripts/make_radar_observations.py" \
  --cycle "$CYCLE" --input-dir "$RADAR_DIR/input" --wrfinput "$WRF_DIR/wrfinput_d01" \
  --output "$RADAR_DIR/output/ob.radar" --sites "${SITES[@]}" \
  --max-range-km 230 --cells 3 --layer-m 500 --top-km 12 --max-cycle-offset-minutes 20
test -s "$RADAR_DIR/output/ob.radar" || die "No ob.radar produced"
grep -q '^TOTAL NUMBER = *[1-9]' "$RADAR_DIR/output/ob.radar" || die "ob.radar has no usable radar sites"
WORK="$RADAR_DIR/work"
rm -rf "$WORK"; mkdir -p "$WORK"
cp -a "$WRFDA_DIR/run/." "$WORK/"
cp "$WRFDA_DIR/var/run/be.dat.cv5" "$WORK/be.dat"
cp "$WRFDA_DIR/var/build/da_wrfvar.exe" "$WORK/"
cp "$WRFDA_DIR/var/build/da_update_bc.exe" "$WORK/"
cp "$WRF_DIR/wrfinput_d01" "$WORK/fg"
cp "$WRF_DIR/wrfbdy_d01" "$WORK/wrfbdy_d01"
cp "$RADAR_DIR/output/ob.radar" "$WORK/ob.radar"
cp "$RADAR_DIR/input/manifest.json" "$WORK/radar-manifest.json"
cp "$RADAR_DIR/output/ob.radar.report.json" "$WORK/radar-observation-report.json"
python3 - "$WORK/namelist.input" "$CYCLE" "$DX" "$E_WE" "$E_SN" "$E_VERT" "$SF_SURFACE_PHYSICS" "$NUM_SOIL_LAYERS" <<'PY'
import datetime as dt,sys
path,cy,dx,we,sn,vert,lsm,soil=sys.argv[1:]
c=dt.datetime.strptime(cy,"%Y%m%d%H").replace(tzinfo=dt.timezone.utc)
stamp=lambda t:t.strftime("%Y-%m-%d_%H:%M:%S.0000")
start,end=c-dt.timedelta(minutes=20),c+dt.timedelta(minutes=20)
text=f"""&wrfvar1
 var4d = .false.,
 print_detail_radar = .true.,
 print_detail_obs = .true.,
/
&wrfvar2
 analysis_accu = 1200,
/
&wrfvar3
 ob_format = 2,
/
&wrfvar4
 use_radarobs = .true.,
 use_radar_rv = .true.,
 use_radar_rf = .true.,
 radar_rf_opt = 1,
 use_radar_rhv = .false.,
 use_radar_rqv = .false.,
/
&wrfvar5
/
&wrfvar6
 max_ext_its = 1,
 ntmax = 50,
 orthonorm_gradient = .true.,
/
&wrfvar7
 cv_options = 5,
 cloud_cv_options = 1,
/
&wrfvar8
/
&wrfvar9
/
&wrfvar10
 test_transforms = .false.,
 test_gradient = .false.,
/
&wrfvar11
/
&wrfvar12
/
&wrfvar13
/
&wrfvar14
/
&wrfvar15
/
&wrfvar16
/
&wrfvar17
/
&wrfvar18
 analysis_date = "{stamp(c)}",
/
&wrfvar19
/
&wrfvar20
/
&wrfvar21
 time_window_min = "{stamp(start)}",
/
&wrfvar22
 time_window_max = "{stamp(end)}",
/
&time_control
 start_year = {c.year},
 start_month = {c.month},
 start_day = {c.day},
 start_hour = {c.hour},
 end_year = {c.year},
 end_month = {c.month},
 end_day = {c.day},
 end_hour = {c.hour},
/
&fdda
/
&domains
 e_we = {we},
 e_sn = {sn},
 e_vert = {vert},
 dx = {dx}.,
 dy = {dx}.,
/
&dfi_control
/
&tc
/
&physics
 mp_physics = 8,
 ra_lw_physics = 4,
 ra_sw_physics = 4,
 sf_sfclay_physics = 5,
 sf_surface_physics = {lsm},
 bl_pbl_physics = 5,
 cu_physics = 0,
 num_soil_layers = {soil},
/
&scm
/
&dynamics
/
&bdy_control
/
&grib2
/
&fire
/
&namelist_quilt
/
&perturbation
/
"""
open(path,"w").write(text)
PY
cd "$WORK"
ulimit -s unlimited || true
echo "== WRFDA: radial velocity AND reflectivity enabled"
grep -Fq "use_radar_rv = .true.," namelist.input || die "radial velocity disabled"
grep -Fq "use_radar_rf = .true.," namelist.input || die "reflectivity disabled"
set +e
mpirun -np 1 ./da_wrfvar.exe > wrfda.log 2>&1
rc=$?
set -e
cp wrfda.log "$RADAR_DIR/wrfda.log" || true
cp rsl.out.* rsl.error.* "$RADAR_DIR/" 2>/dev/null || true
if [[ $rc -ne 0 || ! -s wrfvar_output ]]; then
  tail -n 160 wrfda.log || true
  tail -n 160 rsl.error.0000 2>/dev/null || true
  die "WRFDA failed with BOTH radar types enabled; preserving diagnostics instead of silently disabling reflectivity"
fi
cat > parame.in <<'EOT'
&control_param
 da_file = './wrfvar_output',
 wrf_bdy_file = './wrfbdy_d01',
 wrf_input = './fg',
 domain_id = 1,
 update_lateral_bdy = .true.,
 update_low_bdy = .false.,
 update_lsm = .false.,
 iswater = 17,
/
EOT
./da_update_bc.exe > update_bc.log 2>&1 || { tail -n 100 update_bc.log; die "da_update_bc failed"; }
grep -q "Update_bc completed successfully" update_bc.log || { tail -n 100 update_bc.log; die "da_update_bc did not complete"; }
cp update_bc.log "$RADAR_DIR/"
cp wrfbdy_d01 "$WRF_DIR/wrfbdy_d01"
cp wrfvar_output "$WRF_DIR/wrfinput_d01"
cp wrfvar_output "$RADAR_DIR/wrfvar_output"
echo "== WRFDA radar assimilation completed; radar-adjusted analysis installed"

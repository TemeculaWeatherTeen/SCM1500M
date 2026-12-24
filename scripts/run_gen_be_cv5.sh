#!/usr/bin/env bash
# Generate a CV5 WRFDA background-error file from a curated NMC WRF forecast list.
# Usage: scripts/run_gen_be_cv5.sh /path/to/wrfout-list.txt /path/to/output-dir
set -euo pipefail
LIST=${1:?Usage: $0 wrfout-list.txt output-dir}
OUT=${2:?Usage: $0 wrfout-list.txt output-dir}
GENBE=/opt/WRFDA/gen_be_cv5
[[ -s "$LIST" ]] || { echo "FATAL: WRF output list missing/empty: $LIST" >&2; exit 1; }
[[ -x "$GENBE/gen_be_v3.exe" && -x "$GENBE/combine_be_cv5.exe" ]] || {
  echo "FATAL: CV5 GEN_BE utilities are absent; rebuild the SWRF500M image." >&2; exit 1;
}
mkdir -p "$OUT"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/swrf500m-genbe.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
python3 - "$LIST" "$WORK/flist.txt" <<'PY'
from pathlib import Path
import sys
src, dst = map(Path, sys.argv[1:])
items = [line.strip() for line in src.read_text().splitlines()
         if line.strip() and not line.lstrip().startswith("#")]
if len(items) < 2:
    raise SystemExit("Need at least two WRF forecast files for NMC perturbations.")
missing = [p for p in items if not Path(p).is_file()]
if missing:
    raise SystemExit("Missing WRF files:\n" + "\n".join(missing))
Path(dst).write_text("\n".join(str(Path(p).resolve()) for p in items) + "\n")
print(f"GEN_BE input list: {len(items)} WRF output files")
PY
cp "$GENBE/gen_be_v3.exe" "$GENBE/combine_be_cv5.exe" "$WORK/"
cd "$WORK"
cat > namelist.gen_be_v3 <<'NML'
&gen_be_nml
 nc_list_file = 'flist.txt',
 be_method = 'NMC',
 varnames = 'PSI', 'CHI_U', 'T_U', 'RH', 'PSFC_U',
 do_pert_calc = .true.,
 do_eof_transform = .true.,
 do_slen_calc = .true.,
 slen_opt = 2,
 verbose = .true.,
 write_be_dat_r8 = .true.,
 pert1_read_opt = 2,
/
&ens_nml
/
NML
export OMP_NUM_THREADS=1
./gen_be_v3.exe 2>&1 | tee gen_be.log
for f in be_PSI.dat be_CHI_U.dat be_T_U.dat be_RH.dat be_PSFC_U.dat regcoeff1.dat regcoeff2.dat regcoeff3.dat; do
  [[ -s "$f" ]] || { echo "FATAL: GEN_BE did not produce $f" >&2; exit 1; }
done
./combine_be_cv5.exe 2>&1 | tee combine_cv5.log
[[ -s be.dat ]] || { echo "FATAL: CV5 combiner did not produce be.dat" >&2; exit 1; }
mkdir -p "$OUT"
cp be.dat gen_be.log combine_cv5.log "$OUT/"
cp be_*.dat regcoeff*.dat "$OUT/"
printf 'CV5 background-error file created: %s/be.dat\n' "$OUT"
printf 'Review GEN_BE logs and verify grid/domain compatibility before using it in WRFDA.\n'

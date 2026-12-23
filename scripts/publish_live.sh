#!/usr/bin/env bash
# Publish SWRF500M progress and completed reflectivity products to the live branch.
set -uo pipefail
ROOT="$(pwd)"
RUN="$ROOT/run"
OUT="$ROOT/out"
PUB=/tmp/swrf500m-live-pub
EXIT_FILE=/tmp/swrf500m_exit
LAST_SIGNATURE=""
LAST_PUSH=0

mkdir -p "$OUT" "$ROOT/live_out"
while true; do
  finished=0
  [[ -f "$EXIT_FILE" ]] && finished=1
  stage="Preparing input data"
  pct=0
  cycle=""
  lat="${LAT:-}"
  lon="${LON:-}"
  frames=0

  if [[ -f "$RUN/wrf/rsl.error.0000" ]]; then
    stage="Initializing WRF"
    log="$RUN/wrf/rsl.error.0000"
    if grep -q "Timing for main" "$log" 2>/dev/null; then
      stage="Running model"
      start_epoch=""
      latest_epoch=""
      first_wrfout=$(find "$RUN/wrf" -maxdepth 1 -type f -name 'wrfout_d01_*' | sort | head -n1)
      start_stamp="${first_wrfout##*wrfout_d01_}"
      latest_stamp=$(grep 'Timing for main' "$log" | tail -n1 | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9:]{8}' | tail -n1 || true)
      if [[ -n "$latest_stamp" && -n "$start_stamp" ]]; then
        start_epoch=$(date -u -d "${start_stamp/_/ }" +%s 2>/dev/null || true)
        latest_epoch=$(date -u -d "${latest_stamp/_/ }" +%s 2>/dev/null || true)
        if [[ -n "$start_epoch" && -n "$latest_epoch" ]]; then
          end_epoch=$((start_epoch+5*3600))
          pct=$(( (latest_epoch-start_epoch)*100/(end_epoch-start_epoch) ))
          (( pct < 0 )) && pct=0
          (( pct > 99 )) && pct=99
        fi
      fi
    fi
  fi

  # frames_per_outfile=1 means each completed WRF history time is a
  # separate, closed NetCDF file. Plot newly written files while WRF continues.
  mapfile -t wrfouts < <(find "$RUN/wrf" -maxdepth 1 -type f -name 'wrfout_d01_*' -mmin +0 2>/dev/null | sort)
  wrf_signature="${#wrfouts[@]}:$(printf '%s\n' "${wrfouts[@]}" | tail -n1)"
  if (( finished == 0 )) && [[ ${#wrfouts[@]} -gt 0 && "$wrf_signature" != "${LAST_WRF_SIGNATURE:-}" ]]; then
    first_stamp="${wrfouts[0]##*wrfout_d01_}"
    first_hour="${first_stamp:0:13}"
    first_hour="${first_hour/_/ }"
    cycle=$(date -u -d "$first_hour" +%Y%m%d%H 2>/dev/null || true)
    if [[ -n "$cycle" && -n "$lat" && -n "$lon" ]]; then
      container_files=()
      for f in "${wrfouts[@]}"; do container_files+=("/work/run/wrf/${f##*/}"); done
      image="ghcr.io/${GITHUB_REPOSITORY_OWNER,,}/swrf500m:latest"
      docker run --rm --cpu-shares 128 --user "$(id -u):$(id -g)" -e MPLCONFIGDIR=/tmp \
        -v "$ROOT":/work "$image" python3 /work/scripts/plot_reflectivity.py \
        "${container_files[@]}" --out /work/out/reflectivity --cycle "$cycle" \
        --lat "$lat" --lon "$lon" --dx 500 || echo "Live reflectivity plotting will retry on the next poll"
      LAST_WRF_SIGNATURE="$wrf_signature"
    fi
  fi

  if [[ -d "$OUT/reflectivity" ]]; then
    frames=$(find "$OUT/reflectivity" -maxdepth 1 -type f -name 'refl_*.png' 2>/dev/null | wc -l | tr -d ' ')
  fi
  if (( finished )); then
    if [[ "$(cat "$EXIT_FILE" 2>/dev/null)" == "0" ]]; then
      stage="Complete"; pct=100
    else
      stage="Run failed"
    fi
  fi

  signature="$stage|$pct|$frames|$(find "$OUT/reflectivity" -maxdepth 1 -type f -printf '%f %s %T@\n' 2>/dev/null | sort | tail -n 1)"
  now=$(date +%s)
  if [[ "$signature" != "$LAST_SIGNATURE" || $((now-LAST_PUSH)) -ge 120 || $finished -eq 1 ]]; then
    rm -rf "$PUB"
    mkdir -p "$PUB/reflectivity" "$PUB/logs"
    if [[ -d "$OUT/reflectivity" ]]; then cp -a "$OUT/reflectivity/." "$PUB/reflectivity/" 2>/dev/null || true; fi
    [[ -f "$OUT/run_metadata.json" ]] && cp "$OUT/run_metadata.json" "$PUB/"
    for f in "$RUN/wrf/rsl.error.0000" "$RUN/wrf/rsl.out.0000" "$RUN/wrf/wrf.log" "$RUN/wrf/real.log"; do
      [[ -f "$f" ]] && cp "$f" "$PUB/logs/"
    done
    cat > "$PUB/status.json" <<EOF
{"project":"SWRF500M","stage":"$stage","percent":$pct,"reflectivity_frames":$frames,"updated_utc":"$(date -u +%Y-%m-%dT%H:%M:%SZ)","run_number":"${GITHUB_RUN_NUMBER:-}","center":{"latitude":"$lat","longitude":"$lon"}}
EOF
    cat > "$PUB/index.html" <<'HTML'
<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>SWRF500M Live</title>
<style>body{font:15px system-ui;background:#101827;color:#e8eef7;max-width:1000px;margin:auto;padding:18px}a{color:#7cc4ff}.status{padding:12px;background:#1c2a3d;border-radius:8px}iframe{width:100%;height:850px;border:0;background:#101827}</style>
<h1>SWRF500M Live</h1><div class="status"><p id="stage">Loading status…</p><progress id="progress" max="100" value="0" style="width:100%"></progress><p id="detail"></p></div>
<p><a href="status.json">status.json</a> · <a href="run_metadata.json">run metadata</a> · <a href="logs/rsl.error.0000">WRF log</a></p>
<div id="viewer"></div><script>
async function refresh(){try{const s=await(await fetch('status.json?'+Date.now())).json();document.getElementById('stage').textContent=s.stage;document.getElementById('progress').value=s.percent;document.getElementById('detail').textContent=s.percent+'% · '+s.reflectivity_frames+' reflectivity frames · '+s.updated_utc;if(s.reflectivity_frames){document.getElementById('viewer').innerHTML='<iframe src="reflectivity/index.html?'+Date.now()+'"></iframe>'}}catch(e){document.getElementById('stage').textContent='Waiting for first status update'}}refresh();setInterval(refresh,30000);
</script></html>
HTML
    git -C "$PUB" init -q -b live
    git -C "$PUB" add -A
    git -C "$PUB" -c user.name=swrf500m-bot -c user.email=swrf500m-bot@users.noreply.github.com commit -qm "SWRF500M live update"
    if git -C "$PUB" push -qf "https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" live; then
      LAST_SIGNATURE="$signature"; LAST_PUSH="$now"
      echo "Published SWRF500M live update: $stage ($pct%), $frames frames"
    else
      echo "SWRF500M live branch push failed"
    fi
  fi
  (( finished )) && break
  sleep 120
done

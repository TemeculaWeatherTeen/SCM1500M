#!/usr/bin/env python3
"""Create composite-reflectivity PNGs and a lightweight frame viewer."""
import argparse
import datetime as dt
import glob
import json
import os

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import BoundaryNorm, ListedColormap
import numpy as np
from netCDF4 import Dataset, chartostring

COLORS = ["#04e9e7", "#019ff4", "#0300f4", "#02fd02", "#01c501", "#008e00",
          "#fdf802", "#e5bc00", "#fd9500", "#fd0000", "#d40000", "#bc0000", "#f800fd"]
LEVELS = list(range(5, 75, 5))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("files", nargs="+")
    ap.add_argument("--out", required=True)
    ap.add_argument("--cycle", required=True)
    ap.add_argument("--lat", type=float, required=True)
    ap.add_argument("--lon", type=float, required=True)
    ap.add_argument("--dx", type=int, default=500)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    cmap = ListedColormap(COLORS)
    norm = BoundaryNorm(LEVELS, cmap.N)
    frames = []
    for path in sorted(a.files):
        with Dataset(path) as ds:
            lat = np.asarray(ds["XLAT"][0])
            lon = np.asarray(ds["XLONG"][0])
            refl = np.ma.filled(ds["REFL_10CM"][:], np.nan)
            comp = np.nanmax(refl, axis=1) if refl.ndim == 4 else refl
            times = chartostring(ds["Times"][:])
        for i, field in enumerate(comp):
            stamp = str(times[i]).strip()
            valid = dt.datetime.strptime(stamp, "%Y-%m-%d_%H:%M:%S")
            name = f"refl_{valid:%Y%m%d_%H%M}.png"
            fig, ax = plt.subplots(figsize=(8, 7), dpi=120)
            ax.set_facecolor("#dce7ef")
            mesh = ax.pcolormesh(lon, lat, np.ma.masked_invalid(field), cmap=cmap, norm=norm, shading="auto")
            ax.plot(a.lon, a.lat, marker="+", color="black", markersize=12, markeredgewidth=2)
            ax.set_title(f"SWRF500M composite reflectivity | {valid:%Y-%m-%d %H:%M} UTC\n"
                         f"{a.dx} m grid | HRRR init {a.cycle}Z")
            ax.set_xlabel("Longitude"); ax.set_ylabel("Latitude")
            fig.colorbar(mesh, ax=ax, label="dBZ", ticks=LEVELS)
            fig.tight_layout()
            fig.savefig(os.path.join(a.out, name))
            plt.close(fig)
            frames.append({"utc": valid.strftime("%Y-%m-%d %H:%MZ"), "image": name})
    if not frames:
        raise RuntimeError("No reflectivity frames found; check REFL_10CM in WRF output")
    payload = {"cycle": a.cycle, "center": [a.lat, a.lon], "frames": frames}
    with open(os.path.join(a.out, "frames.json"), "w") as f:
        json.dump(payload, f, indent=2)
    html = """<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>SWRF500M Reflectivity</title><style>body{font:15px system-ui;background:#101827;color:#e8eef7;max-width:1000px;margin:auto;padding:16px}img{width:100%;height:auto;border:1px solid #40516a}input{width:100%}</style>
<h2>SWRF500M Composite Reflectivity</h2><p id="label"></p><input id="frame" type="range" min="0" value="0"><img id="map" alt="WRF composite reflectivity">
<script>const D=__DATA__;const r=document.getElementById('frame'),i=document.getElementById('map'),l=document.getElementById('label');r.max=D.frames.length-1;function show(){let f=D.frames[+r.value];i.src=f.image;l.textContent=f.utc+' | '+D.center[0]+', '+D.center[1]+' | HRRR '+D.cycle+'Z'}r.oninput=show;show();</script>"""
    with open(os.path.join(a.out, "index.html"), "w") as f:
        f.write(html.replace("__DATA__", json.dumps(payload)))


if __name__ == "__main__":
    main()

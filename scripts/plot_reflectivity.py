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
    ap.add_argument("--umove", type=float, default=0.0)
    ap.add_argument("--vmove", type=float, default=0.0)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    cmap = ListedColormap(COLORS)
    norm = BoundaryNorm(LEVELS, cmap.N)
    frames = []
    start = None
    if a.cycle != "test":
        start = dt.datetime.strptime(a.cycle, "%Y%m%d%H")
    for path in sorted(a.files):
        with Dataset(path) as ds:
            seconds = float(ds["time"][0])
            field = np.ma.filled(ds["cref"][0], np.nan)
            # the grid moves with the mean wind; add that back to get map position
            east = np.asarray(ds["xh"][:]) + float(np.ravel(ds["umove"][:])[0] if "umove" in ds.variables else a.umove) * seconds / 1000
            north = np.asarray(ds["yh"][:]) + float(np.ravel(ds["vmove"][:])[0] if "vmove" in ds.variables else a.vmove) * seconds / 1000
        lat = a.lat + north / 111.2
        lon = a.lon + east / (111.2 * np.cos(np.radians(a.lat)))
        for field in [field]:
            valid = (start or dt.datetime(2000, 1, 1)) + dt.timedelta(seconds=round(seconds))
            name = f"refl_{valid:%Y%m%d_%H%M}.png"
            fig, ax = plt.subplots(figsize=(8, 7), dpi=120)
            ax.set_facecolor("#dce7ef")
            mesh = ax.pcolormesh(lon, lat, np.ma.masked_invalid(field), cmap=cmap, norm=norm, shading="auto")
            ax.plot(a.lon, a.lat, marker="+", color="black", markersize=12, markeredgewidth=2)
            ax.set_title(f"SCM1500M composite reflectivity | {valid:%Y-%m-%d %H:%M} UTC\n"
                         f"CM1 500 m idealized | HRRR environment {a.cycle}")
            ax.set_xlabel("Longitude"); ax.set_ylabel("Latitude")
            fig.colorbar(mesh, ax=ax, label="dBZ", ticks=LEVELS)
            fig.tight_layout()
            fig.savefig(os.path.join(a.out, name))
            plt.close(fig)
            frames.append({"utc": valid.strftime("%Y-%m-%d %H:%MZ"), "image": name})
    if not frames:
        raise RuntimeError("No reflectivity frames found; check cref in CM1 output")
    payload = {"cycle": a.cycle, "center": [a.lat, a.lon], "frames": frames}
    with open(os.path.join(a.out, "frames.json"), "w") as f:
        json.dump(payload, f, indent=2)
    html = """<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>SCM1500M Reflectivity</title><style>body{font:15px system-ui;background:#101827;color:#e8eef7;max-width:1000px;margin:auto;padding:16px}img{width:100%;height:auto;border:1px solid #40516a}input{width:100%}</style>
<h2>SCM1500M Composite Reflectivity</h2><p id="label"></p><input id="frame" type="range" min="0" value="0"><img id="map" alt="CM1 composite reflectivity">
<script>const D=__DATA__;const r=document.getElementById('frame'),i=document.getElementById('map'),l=document.getElementById('label');r.max=D.frames.length-1;function show(){let f=D.frames[+r.value];i.src=f.image;l.textContent=f.utc+' | '+D.center[0]+', '+D.center[1]+' | HRRR '+D.cycle+'Z'}r.oninput=show;show();</script>"""
    with open(os.path.join(a.out, "index.html"), "w") as f:
        f.write(html.replace("__DATA__", json.dumps(payload)))


if __name__ == "__main__":
    main()

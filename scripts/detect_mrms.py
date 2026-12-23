#!/usr/bin/env python3
"""Find the maximum MRMS merged-reflectivity composite pixel in CONUS."""
import argparse
import datetime as dt
import gzip
import json
import tempfile
import urllib.request

import numpy as np
import pygrib
from global_land_mask import globe

URL = "https://mrms.ncep.noaa.gov/2D/MergedReflectivityQCComposite/MRMS_MergedReflectivityQCComposite.latest.grib2.gz"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--threshold", type=float, default=50.0)
    ap.add_argument("--out", default="mrms_detection.json")
    args = ap.parse_args()
    req = urllib.request.Request(URL, headers={"User-Agent": "SWRF500M/1.0"})
    with urllib.request.urlopen(req, timeout=90) as response:
        payload = response.read()
    if len(payload) < 1000:
        raise RuntimeError(f"MRMS latest file is unexpectedly small ({len(payload)} bytes)")
    with tempfile.NamedTemporaryFile(suffix=".grib2") as tmp:
        tmp.write(gzip.decompress(payload))
        tmp.flush()
        grbs = pygrib.open(tmp.name)
        try:
            grb = grbs.message(1)
            values = np.asarray(np.ma.filled(grb.values, np.nan), dtype=float)
            lats, lons = grb.latlons()
            valid_time = getattr(grb, "validDate", None)
        finally:
            grbs.close()

    if valid_time is not None:
        if valid_time.tzinfo is None:
            valid_time = valid_time.replace(tzinfo=dt.timezone.utc)
        age_minutes = (dt.datetime.now(dt.timezone.utc) - valid_time).total_seconds() / 60.0
        if age_minutes > 20 or age_minutes < -2:
            raise RuntimeError(f"Latest MRMS composite is stale or future-dated ({age_minutes:.1f} minutes old)")
    else:
        age_minutes = None

    # GRIB longitude conventions vary: some grids report western longitudes
    # as positive degrees east (e.g. 235) instead of negative degrees west.
    # Normalize every coordinate to [-180, 180) before applying the CONUS box.
    lons = (np.asarray(lons, dtype=float) + 180.0) % 360.0 - 180.0
    lats = np.asarray(lats, dtype=float)
    valid_values = np.isfinite(values) & (values > -90.0) & (values < 100.0)

    # CONUS bounds plus a high-resolution global land mask. This prevents
    # offshore Atlantic/Pacific echoes from becoming the model center.
    conus_bounds = ((lats >= 24.0) & (lats <= 50.0) &
                    (lons >= -125.0) & (lons <= -66.0))
    candidate = conus_bounds & valid_values
    land = np.zeros(values.shape, dtype=bool)
    if np.any(candidate):
        land[candidate] = globe.is_land(lats[candidate], lons[candidate])
    conus = candidate & land
    if not np.any(conus):
        raise RuntimeError(
            "MRMS grid contained no valid CONUS land pixels. "
            f"Grid shape={values.shape}; "
            f"latitude range={np.nanmin(lats):.3f}..{np.nanmax(lats):.3f}; "
            f"normalized longitude range={np.nanmin(lons):.3f}..{np.nanmax(lons):.3f}; "
            f"valid reflectivity pixels={int(valid_values.sum())}; "
            f"valid land reflectivity pixels={int(conus.sum())}; "
            f"reflectivity range among valid pixels="
            f"{(float(np.nanmin(values[valid_values])), float(np.nanmax(values[valid_values]))) if np.any(valid_values) else 'none'}"
        )
    masked = np.where(conus, values, -np.inf)
    iy, ix = np.unravel_index(np.argmax(masked), masked.shape)
    maximum = float(masked[iy, ix])
    result = {
        "source": URL,
        "product": "MRMS_MergedReflectivityQCComposite",
        "checked_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "valid_time_utc": valid_time.isoformat() if valid_time else None,
        "age_minutes": round(age_minutes, 1) if age_minutes is not None else None,
        "max_dbz": round(maximum, 2),
        "latitude": round(float(lats[iy, ix]), 5),
        "longitude": round(float(lons[iy, ix]), 5),
        "threshold_dbz": args.threshold,
        "threshold_met": bool(maximum >= args.threshold),
        "grid_shape": list(values.shape),
    }
    with open(args.out, "w") as fh:
        json.dump(result, fh, indent=2)
        fh.write("\n")
    print(json.dumps(result, indent=2))
    if maximum < args.threshold:
        print(f"CONUS maximum {maximum:.1f} dBZ is below {args.threshold:.1f} dBZ; no model run.")
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

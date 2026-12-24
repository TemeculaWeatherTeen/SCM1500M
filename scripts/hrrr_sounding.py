#!/usr/bin/env python3
"""Make a CM1 input_sounding from the newest HRRR analysis around a point."""
import argparse, datetime as dt, json, urllib.request
import numpy as np
import pygrib

BASE = "https://noaa-hrrr-bdp-pds.s3.amazonaws.com"


def get(url, rng=None):
    req = urllib.request.Request(url, headers={"Range": f"bytes={rng}"} if rng else {})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def newest_cycle():
    now = dt.datetime.now(dt.timezone.utc).replace(minute=0, second=0, microsecond=0)
    for back in range(12):
        c = now - dt.timedelta(hours=back)
        url = f"{BASE}/hrrr.{c:%Y%m%d}/conus/hrrr.t{c:%H}z.wrfprsf00.grib2"
        try:
            return c, url, get(url + ".idx").decode().splitlines()
        except OSError:
            pass
    raise SystemExit("No recent HRRR analysis found")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lat", type=float, required=True)
    ap.add_argument("--lon", type=float, required=True)
    a = ap.parse_args()
    cycle, url, idx = newest_cycle()
    rows = [line.split(":") for line in idx]
    near = {("PRES", "surface"), ("HGT", "surface"), ("TMP", "2 m above ground"),
            ("SPFH", "2 m above ground"), ("UGRD", "10 m above ground"), ("VGRD", "10 m above ground")}
    data, box = {}, None
    for n, r in enumerate(rows):
        var, level = r[3], r[4]
        iso = level.endswith(" mb") and var in ("HGT", "TMP", "SPFH", "UGRD", "VGRD")
        if not (iso or (var, level) in near):
            continue
        end = int(rows[n + 1][1]) - 1 if n + 1 < len(rows) else ""
        g = pygrib.fromstring(get(url, f"{r[1]}-{end}"))
        if box is None:
            la, lo = g.latlons()
            d = (la - a.lat) ** 2 + (((lo - a.lon + 180) % 360 - 180) * np.cos(np.radians(a.lat))) ** 2
            j, i = np.unravel_index(np.argmin(d), d.shape)
            if d[j, i] > 0.1:
                raise SystemExit("Center is outside the HRRR CONUS grid")
            box = (slice(max(j - 17, 0), j + 18), slice(max(i - 17, 0), i + 18))  # about 100 km
        # median over the box, so one storm-filled column does not define the environment
        data[(var, level)] = float(np.median(g.values[box]))

    # HRRR winds are relative to its Lambert grid; rotate to east/north.
    ang = np.sin(np.radians(38.5)) * np.radians(((a.lon + 97.5 + 180) % 360) - 180)

    def rotate(u, v):
        return u * np.cos(ang) + v * np.sin(ang), v * np.cos(ang) - u * np.sin(ang)

    def theta(t, p):
        return t * (100000.0 / p) ** 0.2854

    def mixing(q):
        return 1000.0 * max(q, 0) / (1 - q)

    psfc, zsfc = data[("PRES", "surface")], data[("HGT", "surface")]
    # Labels can be decimal ("1013.2 mb"). Use only levels that have all five fields.
    need = ("HGT", "TMP", "SPFH", "UGRD", "VGRD")
    levels = sorted((l for v, l in data if v == "TMP" and l.endswith(" mb")
                     and all((n, l) in data for n in need)),
                    key=lambda l: float(l.split()[0]), reverse=True)
    prof = []
    u10, v10 = rotate(data[("UGRD", "10 m above ground")], data[("VGRD", "10 m above ground")])
    prof.append((10.0, theta(data[("TMP", "2 m above ground")], psfc),
                 mixing(data[("SPFH", "2 m above ground")]), u10, v10))
    for l in levels:
        p = float(l.split()[0])
        z = data[("HGT", l)] - zsfc
        if p * 100 >= psfc or z <= prof[-1][0] + 20:
            continue
        u, v = rotate(data[("UGRD", l)], data[("VGRD", l)])
        prof.append((z, theta(data[("TMP", l)], p * 100), mixing(data[("SPFH", l)]), u, v))
    if prof[-1][0] < 18000:
        raise SystemExit("Sounding does not reach the model top")

    with open("input_sounding", "w") as f:
        f.write(f"{psfc / 100:.2f} {prof[0][1]:.2f} {prof[0][2]:.3f}\n")
        for row in prof:
            f.write("{:.1f} {:.2f} {:.3f} {:.2f} {:.2f}\n".format(*row))
    # Grid motion: 0-6 km mean wind, so the storm stays near the domain center.
    z = np.arange(0, 6001, 250)
    um, vm = (float(np.interp(z, [r[0] for r in prof], [r[k] for r in prof]).mean()) for k in (3, 4))
    with open("sounding.json", "w") as f:
        json.dump({"cycle": f"{cycle:%Y%m%d%H}", "umove": round(um, 2), "vmove": round(vm, 2)}, f)


if __name__ == "__main__":
    main()

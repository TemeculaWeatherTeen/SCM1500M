#!/usr/bin/env python3
"""Select nearby operational WSR-88D sites for a storm-centered WRF domain."""
from __future__ import annotations
import argparse, json, math, urllib.request
from pathlib import Path

API = "https://api.weather.gov/radar/stations"

def haversine_km(lat1, lon1, lat2, lon2):
    r=6371.0088
    p1,p2=math.radians(lat1),math.radians(lat2)
    dp=math.radians(lat2-lat1); dl=math.radians(lon2-lon1)
    a=math.sin(dp/2)**2+math.cos(p1)*math.cos(p2)*math.sin(dl/2)**2
    return 2*r*math.asin(math.sqrt(a))

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--lat",type=float,required=True)
    p.add_argument("--lon",type=float,required=True)
    p.add_argument("--count",type=int,default=4)
    p.add_argument("--max-range-km",type=float,default=230)
    p.add_argument("--output",type=Path,default=Path("radar-sites.json"))
    a=p.parse_args()
    req=urllib.request.Request(API,headers={"User-Agent":"SWRF500M/1.0 (public research weather model)","Accept":"application/geo+json"})
    with urllib.request.urlopen(req,timeout=45) as response:
        payload=json.load(response)
    candidates=[]
    for feature in payload.get("features",[]):
        prop=feature.get("properties") or {}
        geom=feature.get("geometry") or {}
        coords=geom.get("coordinates") or []
        if len(coords)<2: continue
        site=str(prop.get("id") or prop.get("stationIdentifier") or "").upper()
        stype=str(prop.get("stationType") or prop.get("type") or "").upper()
        if len(site)!=4 or not site.startswith(("K","P")): continue
        if stype and "WSR" not in stype and "NEXRAD" not in stype: continue
        lon,lat=float(coords[0]),float(coords[1])
        if not (20<=lat<=55 and -130<=lon<=-60): continue
        distance=haversine_km(a.lat,a.lon,lat,lon)
        if distance<=a.max_range_km:
            candidates.append({"site":site,"latitude":lat,"longitude":lon,"distance_km":round(distance,1),"name":prop.get("name","")})
    candidates.sort(key=lambda x:x["distance_km"])
    selected=candidates[:a.count]
    if not selected:
        raise SystemExit(f"No WSR-88D sites found within {a.max_range_km:g} km of {a.lat:.3f},{a.lon:.3f}")
    result={"center":{"latitude":a.lat,"longitude":a.lon},"max_range_km":a.max_range_km,"selected":selected}
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps(result,indent=2)+"\n")
    print("Selected radar sites:",", ".join(f"{x['site']} ({x['distance_km']} km)" for x in selected))
if __name__=="__main__": main()

# SCM1500M

Experimental 500 m CM1 storm simulations. MRMS picks the strongest storm (50 dBZ or more), or you set a center.

**This is an idealized simulation, not a real-data forecast.** CM1 is given one environmental sounding (median of the newest HRRR analysis within about 50 km) and a warm bubble starts a storm in the middle of a 60 km domain. It does not place existing storms where radar sees them, and it has no terrain, fronts, radar assimilation, radiation or surface fluxes. Use it to ask "what kind of storm could this environment support?", not "where will this storm be?". Use NWS products for safety decisions.

Run **build-cm1-image** in Actions first, then **forecast**. The half-width setting is currently unused.

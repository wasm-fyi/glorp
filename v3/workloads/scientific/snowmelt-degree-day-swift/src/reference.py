"""Track water equivalent and soil thawing in a degree-day melt model."""

result = 17
for year in range(33):
    sites = [(410 + 13 * i, 39) for i in range(48)]
    for day in range(180):
        for basin, (water, cold) in enumerate(sites):
            temperature = day // 6 - 23 - basin // 11 + (19 * day + 13 * basin + 17 * year) % 17
            precipitation = (13 * day + 31 * basin + 7 * year + day // 19 * 11) % 38
            runoff = 0
            if temperature <= 0:
                water, cold = water + precipitation, min(90, cold - temperature)
            else:
                energy = temperature * (3 + basin % 4) + precipitation // 3
                melt = min(water, max(0, energy - cold))
                water, cold = water - melt, max(0, cold - energy)
                runoff = melt + precipitation
            sites[basin] = water, cold
            if day % 3 == 0:
                result = (result * 31 + 17 * runoff + water + 3 * cold) % 16777213
print(result)

package main

var (
	gRows   [NumRows]FactRow
	gAgg    HashAggregator
	gSorted [TableCap]GroupSlot
)

func fnv64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	generateFacts(&gRows)

	h := uint64(14695981039346656037)

	// Query 1: Full-table 3-column GROUP BY (TenantID, RegionID, ServiceID), HAVING Count >= 3
	gAgg.Reset()
	for i := 0; i < NumRows; i++ {
		r := &gRows[i]
		key := packGroupKey3(r.TenantID, r.RegionID, r.ServiceID)
		gAgg.Accumulate(key, r.LatencyUs, r.BytesSent, r.Status >= 500)
	}

	var totalCount uint64
	for i := uint32(0); i < gAgg.NumGroups; i++ {
		totalCount += gAgg.Slots[gAgg.ActiveIdx[i]].Count
	}
	if totalCount != NumRows {
		return 0xDEAD0001
	}

	n1 := compactAndSortGroups(&gAgg, 3, &gSorted)
	h = fnv64(h, uint64(gAgg.NumGroups))
	h = fnv64(h, uint64(n1))
	h = fnv64(h, gAgg.Probes)
	h = fnv64(h, gAgg.Collisions)
	h = hashGroupResults(&gSorted, n1, h)

	// Query 2: Filtered 2-column GROUP BY (RegionID, ServiceID) WHERE Status >= 400
	gAgg.Reset()
	for i := 0; i < NumRows; i++ {
		r := &gRows[i]
		if r.Status < 400 {
			continue
		}
		key := packGroupKey2(r.RegionID, r.ServiceID)
		gAgg.Accumulate(key, r.LatencyUs, r.BytesSent, r.Status >= 500)
	}

	n2 := compactAndSortGroups(&gAgg, 1, &gSorted)
	h = fnv64(h, uint64(gAgg.NumGroups))
	h = fnv64(h, uint64(n2))
	h = hashGroupResults(&gSorted, n2, h)

	return h
}

func main() {}

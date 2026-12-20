package main

func fnv1a64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h = (h ^ (v & 0xFF)) * 1099511628211
		v >>= 8
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	acc := uint64(0x54454D504F52414C) // "TEMPORAL"

	for netIdx := 0; netIdx < 3; netIdx++ {
		numNodes := 512 + netIdx*256
		numContacts := 8192 + netIdx*4096
		horizon := int32(1200 + netIdx*400)
		seed := uint64(0x1122334455667788) + uint64(netIdx)*0x9e3779b97f4a7c15

		generateTemporalNetwork(numNodes, numContacts, horizon, seed)
		resetTemporalTables()
		sortContactsChronological()

		for q := 0; q < 4; q++ {
			src := uint16((q*137 + netIdx*31) % numNodes)
			tAlpha := int32(q * 80)
			tOmega := horizon
			runEarliestArrival(src, tAlpha, tOmega)
			runFastestPaths(src, tAlpha, tOmega)
			st := summarizeTemporalTables()
			acc = fnv1a64(acc, (uint64(st.ReachCount)<<32)|uint64(st.TableCRC32))
			acc = fnv1a64(acc, uint64(st.ArrSum)^(uint64(st.MinDurSum)<<8))
			acc = fnv1a64(acc, uint64(st.ShortestHops)^uint64(st.AvgLatencyQ16)^uint64(st.AvgMinDurQ16))
		}

		// Reverse arrival pass for latest departure to target hubs
		sortContactsReverseArrival()
		for q := 0; q < 4; q++ {
			dst := uint16((q*193 + 17) % numNodes)
			runLatestDeparture(dst, int32(q*60), horizon)
			st := summarizeTemporalTables()
			acc = fnv1a64(acc, (uint64(st.ReachCount)<<32)|uint64(st.TableCRC32))
			acc = fnv1a64(acc, uint64(st.ArrSum)^uint64(st.LatestDepSum))
			acc = fnv1a64(acc, uint64(st.MinDurSum)^(uint64(st.ShortestHops)<<16)^uint64(st.AvgLatencyQ16))
		}
	}

	return acc
}

func main() {}

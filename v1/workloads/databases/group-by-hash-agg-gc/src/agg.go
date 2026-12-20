package main

import "math"

const (
	TableCap  = 8192
	TableMask = TableCap - 1
)

type GroupSlot struct {
	Key        uint64
	Occupied   bool
	Count      uint64
	SumLat     int64
	MinLat     int64
	MaxLat     int64
	SumBytes   int64
	ErrorCount uint64
	MeanLat    float64
	M2Lat      float64
	SumLatSq   uint64
}

type HashAggregator struct {
	Slots      [TableCap]GroupSlot
	ActiveIdx  [TableCap]uint32
	NumGroups  uint32
	Probes     uint64
	Collisions uint64
}

func fnv1aKeyHash(key uint64) uint64 {
	h := uint64(14695981039346656037)
	for i := 0; i < 8; i++ {
		b := (key >> uint(i*8)) & 0xFF
		h ^= b
		h *= 1099511628211
	}
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func (a *HashAggregator) Reset() {
	for i := 0; i < TableCap; i++ {
		a.Slots[i].Occupied = false
	}
	a.NumGroups = 0
	a.Probes = 0
	a.Collisions = 0
}

func (a *HashAggregator) Accumulate(key uint64, lat, bytes int64, isErr bool) {
	idx := uint32(fnv1aKeyHash(key)) & TableMask
	for {
		a.Probes++
		s := &a.Slots[idx]
		if !s.Occupied {
			s.Occupied = true
			s.Key = key
			s.Count = 1
			s.SumLat = lat
			s.MinLat = lat
			s.MaxLat = lat
			s.SumBytes = bytes
			if isErr {
				s.ErrorCount = 1
			} else {
				s.ErrorCount = 0
			}
			s.MeanLat = float64(lat)
			s.M2Lat = 0.0
			s.SumLatSq = uint64(lat) * uint64(lat)
			a.ActiveIdx[a.NumGroups] = idx
			a.NumGroups++
			return
		}
		if s.Key == key {
			s.Count++
			s.SumLat += lat
			if lat < s.MinLat {
				s.MinLat = lat
			}
			if lat > s.MaxLat {
				s.MaxLat = lat
			}
			s.SumBytes += bytes
			if isErr {
				s.ErrorCount++
			}
			// Welford online mean & M2 update
			x := float64(lat)
			delta := x - s.MeanLat
			s.MeanLat += delta / float64(s.Count)
			delta2 := x - s.MeanLat
			s.M2Lat += delta * delta2
			s.SumLatSq += uint64(lat) * uint64(lat)
			return
		}
		a.Collisions++
		idx = (idx + 1) & TableMask
	}
}

func packGroupKey3(tenant uint16, region, service uint8) uint64 {
	return (uint64(tenant) << 16) | (uint64(region) << 8) | uint64(service)
}

func packGroupKey2(region, service uint8) uint64 {
	return (uint64(region) << 8) | uint64(service)
}

func compactAndSortGroups(a *HashAggregator, minCount uint64, out *[TableCap]GroupSlot) uint32 {
	var n uint32
	for i := uint32(0); i < a.NumGroups; i++ {
		s := a.Slots[a.ActiveIdx[i]]
		if s.Count >= minCount {
			out[n] = s
			n++
		}
	}

	// Deterministic quicksort by (SumLat DESC, Key ASC)
	if n > 1 {
		sortGroupSlice(out, 0, int(n)-1)
	}
	return n
}

func groupLess(a, b *GroupSlot) bool {
	if a.SumLat != b.SumLat {
		return a.SumLat > b.SumLat
	}
	return a.Key < b.Key
}

func sortGroupSlice(arr *[TableCap]GroupSlot, lo, hi int) {
	if hi-lo <= 16 {
		for i := lo + 1; i <= hi; i++ {
			cur := arr[i]
			j := i - 1
			for j >= lo && groupLess(&cur, &arr[j]) {
				arr[j+1] = arr[j]
				j--
			}
			arr[j+1] = cur
		}
		return
	}
	mid := lo + (hi-lo)/2
	pivot := arr[mid]
	i, j := lo, hi
	for i <= j {
		for groupLess(&arr[i], &pivot) {
			i++
		}
		for groupLess(&pivot, &arr[j]) {
			j--
		}
		if i <= j {
			arr[i], arr[j] = arr[j], arr[i]
			i++
			j--
		}
	}
	if lo < j {
		sortGroupSlice(arr, lo, j)
	}
	if i < hi {
		sortGroupSlice(arr, i, hi)
	}
}

func hashGroupResults(groups *[TableCap]GroupSlot, n uint32, h0 uint64) uint64 {
	h := h0
	for i := uint32(0); i < n; i++ {
		g := &groups[i]
		h ^= g.Key
		h *= 1099511628211
		h ^= g.Count
		h *= 1099511628211
		h ^= uint64(g.SumLat)
		h *= 1099511628211
		h ^= (uint64(g.MinLat) << 32) ^ uint64(uint32(g.MaxLat))
		h *= 1099511628211
		h ^= uint64(g.SumBytes) ^ (g.ErrorCount << 17)
		h *= 1099511628211
		h ^= g.SumLatSq
		h *= 1099511628211
		var variance float64
		if g.Count > 1 {
			variance = g.M2Lat / float64(g.Count-1)
		}
		h ^= math.Float64bits(variance)
		h *= 1099511628211
	}
	return h
}

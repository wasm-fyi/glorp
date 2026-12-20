package main

var (
	gEF   EliasFano
	gOrig [MaxN]uint64
)

func xorshift32(s *uint32) uint32 {
	x := *s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*s = x
	return x
}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func refLowerBound(seq []uint64, target uint64) (uint32, uint64, bool) {
	lo := 0
	hi := len(seq)
	for lo < hi {
		mid := lo + ((hi - lo) >> 1)
		if seq[mid] < target {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	if lo >= len(seq) {
		return 0, 0, false
	}
	return uint32(lo), seq[lo], true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	rng := uint32(0xEF202601)
	cur := uint64(5)
	for i := 0; i < MaxN; i++ {
		r := xorshift32(&rng)
		var gap uint64
		if (r & 7) == 0 {
			gap = 1 + uint64(r>>8)%512
		} else {
			gap = 1 + uint64(r>>8)%64
		}
		cur += gap
		gOrig[i] = cur
	}

	gEF.Build(gOrig[:MaxN])

	h := uint64(14695981039346656037)
	h = fnv64(h, uint64(gEF.LowerBits))
	h = fnv64(h, uint64(gEF.HighBitLen))
	h = fnv64(h, uint64(gEF.LowWordLen+gEF.HighWordLen))

	// Verify O(1) Access(i) for every element
	for i := uint32(0); i < MaxN; i++ {
		v := gEF.Access(i)
		if v != gOrig[i] {
			return 0xDEAD0001 ^ uint64(i)
		}
		if (i & 31) == 0 {
			h = fnv64(h, v)
		}
	}

	// Verify 1,000 NextGEQ queries against binary search
	for q := 0; q < 1000; q++ {
		r := xorshift32(&rng)
		var target uint64
		switch q % 5 {
		case 0:
			// Exact hit
			target = gOrig[int(r)%MaxN]
		case 1:
			// Slightly before an element
			idx := int(r) % MaxN
			if gOrig[idx] > 0 {
				target = gOrig[idx] - 1
			}
		case 2:
			// Uniform across universe + overshoot
			target = uint64(r) % (gOrig[MaxN-1] + 500)
		case 3:
			// Near zero
			target = uint64(r & 15)
		default:
			// Near end of sequence
			target = gOrig[MaxN-1] - 5 + uint64(r%16)
		}

		idx1, val1, ok1 := gEF.NextGEQ(target)
		idx2, val2, ok2 := refLowerBound(gOrig[:MaxN], target)
		if ok1 != ok2 || (ok1 && (idx1 != idx2 || val1 != val2)) {
			return 0xDEAD0002 ^ uint64(q)
		}
		if ok1 {
			h = fnv64(h, (uint64(idx1)<<32)^val1)
		} else {
			h = fnv64(h, 0xFFFFFFFFFFFFFFFF)
		}
	}

	return h
}

func main() {}

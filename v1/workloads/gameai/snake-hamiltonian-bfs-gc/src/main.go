package main

func fnv64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	type GameSpec struct {
		w, h     int
		maxTicks uint32
		seed     uint64
	}

	specs := [4]GameSpec{
		{10, 10, 3000, 0x1a2b3c4d5e6f7081},
		{12, 12, 4500, 0x2b3c4d5e6f708192},
		{14, 14, 6000, 0x3c4d5e6f708192a3},
		{16, 16, 8000, 0x4d5e6f708192a3b4},
	}

	h := uint64(14695981039346656037)

	for i := 0; i < len(specs); i++ {
		sp := specs[i]
		st := RunSnakeGame(sp.w, sp.h, sp.maxTicks, sp.seed, &h)
		if st.Collisions != 0 || st.ApplesEaten < 20 {
			return 0xDEAD0000 | uint64(i)
		}
		h = fnv64(h, uint64(st.Ticks))
		h = fnv64(h, uint64(st.ApplesEaten))
		h = fnv64(h, uint64(st.BfsShortcuts))
		h = fnv64(h, uint64(st.CycleFallbacks))
		h = fnv64(h, uint64(st.TailChases))
		h = fnv64(h, uint64(st.FinalLength))
	}

	return h
}

func main() {}

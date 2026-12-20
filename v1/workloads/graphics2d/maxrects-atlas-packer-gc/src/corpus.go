package main

func splitMix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func generateSpriteCorpus(dst []SpriteSpec, count int, seed uint64) []SpriteSpec {
	rng := seed
	dst = dst[:0]
	for i := 0; i < count; i++ {
		r := splitMix64(&rng)
		kind := r & 3
		var w, h int32
		switch kind {
		case 0:
			// Bitmap font glyph (8..26 x 10..28)
			w = int32(8 + ((r >> 4) % 19))
			h = int32(10 + ((r >> 12) % 19))
		case 1:
			// UI icon (16..48 square-ish)
			w = int32(16 + ((r >> 4) % 33))
			h = int32(16 + ((r >> 12) % 33))
		case 2:
			// 9-slice / HUD banner strip (wide or tall)
			if (r & 8) != 0 {
				w = int32(40 + ((r >> 4) % 72))
				h = int32(12 + ((r >> 12) % 20))
			} else {
				w = int32(12 + ((r >> 4) % 20))
				h = int32(40 + ((r >> 12) % 72))
			}
		default:
			// Larger sprite / tile chunk (28..84)
			w = int32(28 + ((r >> 4) % 57))
			h = int32(28 + ((r >> 12) % 57))
		}
		dst = append(dst, SpriteSpec{ID: int32(i + 1), W: w, H: h})
	}
	return dst
}

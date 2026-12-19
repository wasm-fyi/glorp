package main

import (
	"encoding/binary"
	"math"
	"sort"
)

const (
	SketchK = 1000
	KmerK   = 21
	BufCap  = SketchK * 2
)

type uint64Slice []uint64

func (s uint64Slice) Len() int           { return len(s) }
func (s uint64Slice) Less(i, j int) bool { return s[i] < s[j] }
func (s uint64Slice) Swap(i, j int)      { s[i], s[j] = s[j], s[i] }

type MashSketch struct {
	Hashes [SketchK]uint64
	Count  int
}

type MashBuilder struct {
	buf       [BufCap]uint64
	len       int
	threshold uint64
}

func rotl64(x uint64, r uint8) uint64 {
	return (x << r) | (x >> (64 - r))
}

func fmix64(k uint64) uint64 {
	k ^= k >> 33
	k *= 0xff51afd7ed558ccd
	k ^= k >> 33
	k *= 0xc4ceb9fe1a85ec53
	k ^= k >> 33
	return k
}

// MurmurHash3_x64_128 (returning lower 64-bit lane h1, matching Mash seed=42)
func murmurHash3_64(data []byte, seed uint64) uint64 {
	const c1 uint64 = 0x87c37b91114253d5
	const c2 uint64 = 0x4cf5ad432745937f

	n := len(data)
	nblocks := n / 16
	h1 := seed
	h2 := seed

	for i := 0; i < nblocks; i++ {
		off := i * 16
		k1 := binary.LittleEndian.Uint64(data[off : off+8])
		k2 := binary.LittleEndian.Uint64(data[off+8 : off+16])

		k1 *= c1
		k1 = rotl64(k1, 31)
		k1 *= c2
		h1 ^= k1
		h1 = rotl64(h1, 27)
		h1 += h2
		h1 = h1*5 + 0x52dce729

		k2 *= c2
		k2 = rotl64(k2, 33)
		k2 *= c1
		h2 ^= k2
		h2 = rotl64(h2, 31)
		h2 += h1
		h2 = h2*5 + 0x38495ab5
	}

	tail := data[nblocks*16:]
	var k1, k2 uint64
	rem := len(tail)
	if rem >= 15 {
		k2 ^= uint64(tail[14]) << 48
	}
	if rem >= 14 {
		k2 ^= uint64(tail[13]) << 40
	}
	if rem >= 13 {
		k2 ^= uint64(tail[12]) << 32
	}
	if rem >= 12 {
		k2 ^= uint64(tail[11]) << 24
	}
	if rem >= 11 {
		k2 ^= uint64(tail[10]) << 16
	}
	if rem >= 10 {
		k2 ^= uint64(tail[9]) << 8
	}
	if rem >= 9 {
		k2 ^= uint64(tail[8])
		k2 *= c2
		k2 = rotl64(k2, 33)
		k2 *= c1
		h2 ^= k2
	}

	if rem >= 8 {
		k1 ^= uint64(tail[7]) << 56
	}
	if rem >= 7 {
		k1 ^= uint64(tail[6]) << 48
	}
	if rem >= 6 {
		k1 ^= uint64(tail[5]) << 40
	}
	if rem >= 5 {
		k1 ^= uint64(tail[4]) << 32
	}
	if rem >= 4 {
		k1 ^= uint64(tail[3]) << 24
	}
	if rem >= 3 {
		k1 ^= uint64(tail[2]) << 16
	}
	if rem >= 2 {
		k1 ^= uint64(tail[1]) << 8
	}
	if rem >= 1 {
		k1 ^= uint64(tail[0])
		k1 *= c1
		k1 = rotl64(k1, 31)
		k1 *= c2
		h1 ^= k1
	}

	h1 ^= uint64(n)
	h2 ^= uint64(n)
	h1 += h2
	h2 += h1
	h1 = fmix64(h1)
	h2 = fmix64(h2)
	h1 += h2
	return h1
}

func (b *MashBuilder) Reset() {
	b.len = 0
	b.threshold = ^uint64(0)
}

func (b *MashBuilder) compact() {
	s := uint64Slice(b.buf[:b.len])
	sort.Sort(s)
	u := 0
	for i := 0; i < b.len; i++ {
		if u == 0 || b.buf[i] != b.buf[u-1] {
			b.buf[u] = b.buf[i]
			u++
			if u == SketchK {
				break
			}
		}
	}
	b.len = u
	if u == SketchK {
		b.threshold = b.buf[SketchK-1]
	}
}

func (b *MashBuilder) Add(h uint64) {
	if h >= b.threshold {
		return
	}
	b.buf[b.len] = h
	b.len++
	if b.len == BufCap {
		b.compact()
	}
}

func (b *MashBuilder) Build(out *MashSketch) {
	b.compact()
	out.Count = b.len
	copy(out.Hashes[:b.len], b.buf[:b.len])
}

func complementBase(b byte) byte {
	switch b {
	case 'A':
		return 'T'
	case 'C':
		return 'G'
	case 'G':
		return 'C'
	default:
		return 'A'
	}
}

func sketchGenome(seq []byte, b *MashBuilder, out *MashSketch) {
	b.Reset()
	var fwd [KmerK]byte
	var rev [KmerK]byte
	for i := 0; i+KmerK <= len(seq); i++ {
		copy(fwd[:], seq[i:i+KmerK])
		for j := 0; j < KmerK; j++ {
			rev[j] = complementBase(fwd[KmerK-1-j])
		}
		// Lexicographical canonical k-mer
		useFwd := true
		for j := 0; j < KmerK; j++ {
			if fwd[j] != rev[j] {
				useFwd = fwd[j] < rev[j]
				break
			}
		}
		var h uint64
		if useFwd {
			h = murmurHash3_64(fwd[:], 42)
		} else {
			h = murmurHash3_64(rev[:], 42)
		}
		b.Add(h)
	}
	b.Build(out)
}

func compareMash(a, b *MashSketch) (jaccard float64, dist float64, shared int, denom int) {
	ia := 0
	ib := 0
	for denom < SketchK && ia < a.Count && ib < b.Count {
		ha := a.Hashes[ia]
		hb := b.Hashes[ib]
		if ha < hb {
			ia++
		} else if hb < ha {
			ib++
		} else {
			shared++
			ia++
			ib++
		}
		denom++
	}
	if denom == 0 {
		return 0, 1.0, 0, 0
	}
	jaccard = float64(shared) / float64(denom)
	if shared == 0 {
		dist = 1.0
	} else {
		dist = -math.Log((2.0*jaccard)/(1.0+jaccard)) / float64(KmerK)
		if dist < 0.0 {
			dist = 0.0
		} else if dist > 1.0 {
			dist = 1.0
		}
	}
	return jaccard, dist, shared, denom
}

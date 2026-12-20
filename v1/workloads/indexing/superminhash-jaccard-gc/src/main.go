package main

import (
	"encoding/binary"
	"math"
	"sort"
)

type u64Slice []uint64

func (s u64Slice) Len() int           { return len(s) }
func (s u64Slice) Less(i, j int) bool { return s[i] < s[j] }
func (s u64Slice) Swap(i, j int)      { s[i], s[j] = s[j], s[i] }

func fnvMix64(h, v uint64) uint64 {
	for i := 0; i < 8; i++ {
		h ^= (v >> uint(i*8)) & 0xFF
		h *= 1099511628211
	}
	return h
}

const sketchSize = 256

type SuperMinHash struct {
	h     [sketchSize]float64
	q     [sketchSize]int32
	p     [sketchSize]int32
	b     [sketchSize]int32
	a     int
	epoch int32
}

func (s *SuperMinHash) Reset() {
	for i := 0; i < sketchSize; i++ {
		s.h[i] = float64(sketchSize)
		s.q[i] = -1
		s.b[i] = 0
	}
	s.b[sketchSize-1] = sketchSize
	s.a = sketchSize - 1
	s.epoch = 0
}

func splitmix64(x uint64) uint64 {
	x += 0x9E3779B97F4A7C15
	x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ^ (x >> 27)) * 0x94D049BB133111EB
	return x ^ (x >> 31)
}

func (s *SuperMinHash) Add(elem uint64) {
	rng := elem ^ 0xD6E8FEB86659FD93
	i := s.epoch
	s.epoch++

	for j := 0; j <= s.a; j++ {
		rng = splitmix64(rng)
		// Uniform [0, 1) using top 53 bits for exact IEEE-754 mantissa precision.
		r := float64(rng>>11) * (1.0 / 9007199254740992.0)

		rng = splitmix64(rng)
		rem := uint64(sketchSize - j)
		k := j + int(rng%rem)

		if s.q[j] != i {
			s.q[j] = i
			s.p[j] = int32(j)
		}
		if s.q[k] != i {
			s.q[k] = i
			s.p[k] = int32(k)
		}
		s.p[j], s.p[k] = s.p[k], s.p[j]

		c := s.p[j]
		val := float64(j) + r
		if val < s.h[c] {
			oldIdx := int(math.Floor(s.h[c]))
			if oldIdx >= sketchSize {
				oldIdx = sketchSize - 1
			}
			s.b[oldIdx]--
			s.b[j]++
			s.h[c] = val
			for s.a > 0 && s.b[s.a] == 0 {
				s.a--
			}
		}
	}
}

func (s *SuperMinHash) Signature(dst *[sketchSize]uint64) {
	for i := 0; i < sketchSize; i++ {
		dst[i] = math.Float64bits(s.h[i])
	}
}

func estimateJaccard(a, b *[sketchSize]uint64) float64 {
	matches := 0
	for i := 0; i < sketchSize; i++ {
		if a[i] == b[i] {
			matches++
		}
	}
	return float64(matches) / float64(sketchSize)
}

func standardMinHash(elems []uint64, dst *[sketchSize]uint64) {
	for k := 0; k < sketchSize; k++ {
		dst[k] = ^uint64(0)
	}
	for _, e := range elems {
		h := e ^ 0x9E3779B97F4A7C15
		for k := 0; k < sketchSize; k++ {
			h = splitmix64(h ^ uint64(k)*0x517CC1B727220A95)
			if h < dst[k] {
				dst[k] = h
			}
		}
	}
}

func exactJaccard(a, b []uint64) float64 {
	sa := sortBufA[:len(a)]
	sb := sortBufB[:len(b)]
	copy(sa, a)
	copy(sb, b)
	sort.Sort(u64Slice(sa))
	sort.Sort(u64Slice(sb))

	ia, ib := 0, 0
	inter, union := 0, 0
	for ia < len(sa) && ib < len(sb) {
		va, vb := sa[ia], sb[ib]
		if va == vb {
			inter++
			union++
			for ia < len(sa) && sa[ia] == va {
				ia++
			}
			for ib < len(sb) && sb[ib] == vb {
				ib++
			}
		} else if va < vb {
			union++
			for ia < len(sa) && sa[ia] == va {
				ia++
			}
		} else {
			union++
			for ib < len(sb) && sb[ib] == vb {
				ib++
			}
		}
	}
	for ia < len(sa) {
		va := sa[ia]
		union++
		for ia < len(sa) && sa[ia] == va {
			ia++
		}
	}
	for ib < len(sb) {
		vb := sb[ib]
		union++
		for ib < len(sb) && sb[ib] == vb {
			ib++
		}
	}
	if union == 0 {
		return 1.0
	}
	return float64(inter) / float64(union)
}

var (
	smhA     SuperMinHash
	smhB     SuperMinHash
	setA     [512]uint64
	setB     [512]uint64
	sortBufA [512]uint64
	sortBufB [512]uint64
	sigA     [sketchSize]uint64
	sigB     [sketchSize]uint64
	stdA     [sketchSize]uint64
	stdB     [sketchSize]uint64
)

func verifyKAT() bool {
	smhA.Reset()
	smhB.Reset()
	for i := uint64(1); i <= 64; i++ {
		smhA.Add(i * 0x10001)
		smhB.Add(i * 0x10001)
	}
	smhA.Signature(&sigA)
	smhB.Signature(&sigB)
	if estimateJaccard(&sigA, &sigB) != 1.0 {
		return false
	}
	// Disjoint set
	smhB.Reset()
	for i := uint64(1000); i < 1064; i++ {
		smhB.Add(i * 0x10001)
	}
	smhB.Signature(&sigB)
	if estimateJaccard(&sigA, &sigB) > 0.1 {
		return false
	}
	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	h := uint64(14695981039346656037)
	var buf [8]byte

	// Test 5 overlap regimes (roughly J = 0.1, 0.25, 0.5, 0.75, 0.9)
	sharedCounts := [5]int{92, 205, 341, 438, 485}
	var sumErrSMH, sumErrStd float64

	for r := 0; r < 5; r++ {
		shared := sharedCounts[r]
		seed := uint64(0xCAFE0001) + uint64(r)*0x12345
		nA := 400 + (r*23)%100
		nB := 400 + (r*37)%100
		if shared > nA {
			shared = nA
		}
		if shared > nB {
			shared = nB
		}

		for i := 0; i < shared; i++ {
			v := splitmix64(seed + uint64(i)*3 + 1)
			setA[i] = v
			setB[i] = v
		}
		for i := shared; i < nA; i++ {
			setA[i] = splitmix64(seed + 0x100000 + uint64(i)*5)
		}
		for i := shared; i < nB; i++ {
			setB[i] = splitmix64(seed + 0x200000 + uint64(i)*7)
		}

		smhA.Reset()
		smhB.Reset()
		for i := 0; i < nA; i++ {
			smhA.Add(setA[i])
		}
		for i := 0; i < nB; i++ {
			smhB.Add(setB[i])
		}
		smhA.Signature(&sigA)
		smhB.Signature(&sigB)

		standardMinHash(setA[:nA], &stdA)
		standardMinHash(setB[:nB], &stdB)

		jExact := exactJaccard(setA[:nA], setB[:nB])
		jSMH := estimateJaccard(&sigA, &sigB)
		jStd := estimateJaccard(&stdA, &stdB)

		errSMH := math.Abs(jSMH - jExact)
		errStd := math.Abs(jStd - jExact)
		if errSMH > 0.15 {
			return 0xDEAD0010 + uint64(r)
		}
		sumErrSMH += errSMH
		sumErrStd += errStd

		binary.LittleEndian.PutUint64(buf[:], math.Float64bits(jExact))
		h = fnvMix64(h, binary.LittleEndian.Uint64(buf[:]))
		h = fnvMix64(h, math.Float64bits(jSMH))
		h = fnvMix64(h, math.Float64bits(jStd))
		for k := 0; k < sketchSize; k += 16 {
			h = fnvMix64(h, sigA[k]^sigB[k])
		}
	}

	h = fnvMix64(h, math.Float64bits(sumErrSMH+sumErrStd))
	return h
}

func main() {}

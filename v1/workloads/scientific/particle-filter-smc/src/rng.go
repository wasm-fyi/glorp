package main

import "math"

type SMCPRNG struct {
	s        [4]uint64
	hasSpare bool
	spare    float64
}

func splitmix64(x *uint64) uint64 {
	*x += 0x9e3779b97f4a7c15
	z := *x
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func rotl64(x uint64, k int) uint64 {
	return (x << k) | (x >> (64 - k))
}

func (r *SMCPRNG) Seed(seed uint64) {
	x := seed
	r.s[0] = splitmix64(&x)
	r.s[1] = splitmix64(&x)
	r.s[2] = splitmix64(&x)
	r.s[3] = splitmix64(&x)
	r.hasSpare = false
	r.spare = 0
}

func (r *SMCPRNG) NextU64() uint64 {
	res := rotl64(r.s[1]*5, 7) * 9
	t := r.s[1] << 17
	r.s[2] ^= r.s[0]
	r.s[3] ^= r.s[1]
	r.s[1] ^= r.s[2]
	r.s[0] ^= r.s[3]
	r.s[2] ^= t
	r.s[3] = rotl64(r.s[3], 45)
	return res
}

func (r *SMCPRNG) Uniform01() float64 {
	u := r.NextU64() >> 11
	return (float64(u) + 0.5) * (1.0 / 9007199254740992.0)
}

func (r *SMCPRNG) Normal01() float64 {
	if r.hasSpare {
		r.hasSpare = false
		return r.spare
	}
	u1 := r.Uniform01()
	if u1 < 1e-15 {
		u1 = 1e-15
	}
	u2 := r.Uniform01()
	rad := math.Sqrt(-2.0 * math.Log(u1))
	ang := 2.0 * math.Pi * u2
	r.spare = rad * math.Sin(ang)
	r.hasSpare = true
	return rad * math.Cos(ang)
}

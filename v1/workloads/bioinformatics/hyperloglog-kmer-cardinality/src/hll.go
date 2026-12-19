package main

import (
	"math"
	"math/bits"
)

const (
	hllP          = 14
	hllM          = 1 << hllP          // 16384 registers
	hllPackedSize = (hllM * 6) / 8     // 12288 bytes (4 registers per 3 bytes)
	hllAlpha16384 = 0.7213 / (1.0 + 1.079/float64(hllM))
	hllSubThresh  = 11500.0 // Heule et al. (2013) HLL++ LinearCounting threshold for p=14
)

// HLLSketch stores 16384 6-bit registers packed tightly into 12288 bytes.
type HLLSketch struct {
	Packed [hllPackedSize]byte
}

func (h *HLLSketch) Reset() {
	for i := range h.Packed {
		h.Packed[i] = 0
	}
}

func (h *HLLSketch) GetReg(idx uint32) uint8 {
	g := (idx >> 2) * 3
	switch idx & 3 {
	case 0:
		return h.Packed[g] & 0x3F
	case 1:
		return (h.Packed[g] >> 6) | ((h.Packed[g+1] & 0x0F) << 2)
	case 2:
		return (h.Packed[g+1] >> 4) | ((h.Packed[g+2] & 0x03) << 4)
	default:
		return h.Packed[g+2] >> 2
	}
}

func (h *HLLSketch) setReg(idx uint32, val uint8) {
	v := val & 0x3F
	g := (idx >> 2) * 3
	switch idx & 3 {
	case 0:
		h.Packed[g] = (h.Packed[g] & 0xC0) | v
	case 1:
		h.Packed[g] = (h.Packed[g] & 0x3F) | (v << 6)
		h.Packed[g+1] = (h.Packed[g+1] & 0xF0) | (v >> 2)
	case 2:
		h.Packed[g+1] = (h.Packed[g+1] & 0x0F) | (v << 4)
		h.Packed[g+2] = (h.Packed[g+2] & 0xFC) | (v >> 4)
	default:
		h.Packed[g+2] = (h.Packed[g+2] & 0x03) | (v << 2)
	}
}

func (h *HLLSketch) AddHash(hash uint64) {
	idx := uint32(hash >> (64 - hllP))
	w := (hash << hllP) | (1 << (hllP - 1))
	rho := uint8(bits.LeadingZeros64(w) + 1)
	if rho > 63 {
		rho = 63
	}
	if rho > h.GetReg(idx) {
		h.setReg(idx, rho)
	}
}

func (h *HLLSketch) Merge(other *HLLSketch) {
	for i := uint32(0); i < hllM; i++ {
		a := h.GetReg(i)
		b := other.GetReg(i)
		if b > a {
			h.setReg(i, b)
		}
	}
}

// hllBiasEstimate approximates the HLL++ empirical bias correction for p=14
// over the low-to-mid cardinality regime (E <= 5*m).
func hllBiasEstimate(rawE float64) float64 {
	// Anchor points (rawEstimate, empiricalBias) derived from Heule et al. (2013) for p=14
	var anchors = [10][2]float64{
		{11000.0, 10850.0},
		{14000.0, 9620.0},
		{18000.0, 7740.0},
		{24000.0, 5180.0},
		{32000.0, 2850.0},
		{42000.0, 1280.0},
		{54000.0, 460.0},
		{66000.0, 140.0},
		{76000.0, 35.0},
		{82000.0, 0.0},
	}
	if rawE <= anchors[0][0] {
		return anchors[0][1]
	}
	if rawE >= anchors[len(anchors)-1][0] {
		return 0.0
	}
	for i := 0; i+1 < len(anchors); i++ {
		x0, y0 := anchors[i][0], anchors[i][1]
		x1, y1 := anchors[i+1][0], anchors[i+1][1]
		if rawE >= x0 && rawE <= x1 {
			t := (rawE - x0) / (x1 - x0)
			return y0 + t*(y1-y0)
		}
	}
	return 0.0
}

func (h *HLLSketch) Estimate() (uint64, uint32) {
	// Precompute 2^(-r) powers for r = 0..63
	var sum float64
	var zeros uint32
	for i := uint32(0); i < hllM; i++ {
		r := h.GetReg(i)
		if r == 0 {
			zeros++
		}
		sum += math.Ldexp(1.0, -int(r))
	}

	rawE := hllAlpha16384 * float64(hllM) * float64(hllM) / sum
	ePrime := rawE
	if rawE <= 5.0*float64(hllM) {
		ePrime = rawE - hllBiasEstimate(rawE)
		if ePrime < 0.0 {
			ePrime = 0.0
		}
	}

	est := ePrime
	if zeros > 0 {
		linH := float64(hllM) * math.Log(float64(hllM)/float64(zeros))
		if linH <= hllSubThresh {
			est = linH
		}
	}

	if est < 0.0 {
		est = 0.0
	}
	return uint64(est + 0.5), zeros
}

func mix64(x uint64) uint64 {
	x ^= x >> 33
	x *= 0xff51afd7ed558ccd
	x ^= x >> 33
	x *= 0xc4ceb9fe1a85ec53
	x ^= x >> 33
	return x
}

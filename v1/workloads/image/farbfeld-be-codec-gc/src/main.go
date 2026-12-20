package main

import (
	"image/color"
)

const (
	MaxW      = 64
	MaxH      = 64
	MaxPixels = MaxW * MaxH
)

var (
	gStraight  [MaxPixels]color.NRGBA64
	gDecoded   [MaxPixels]color.RGBA64
	gDown      [MaxPixels / 4]color.RGBA64
	gUnpremul  [MaxPixels / 4]color.NRGBA64
	gEncoded   [FarbfeldHeaderSize + MaxPixels*8]byte
	gDownBytes [FarbfeldHeaderSize + (MaxPixels/4)*8]byte
)

func fnv1a64Bytes(h uint64, data []byte) uint64 {
	for _, b := range data {
		h ^= uint64(b)
		h *= 1099511628211
	}
	return h
}

func fnv1a64U16(h uint64, v uint16) uint64 {
	h ^= uint64(v & 0xFF)
	h *= 1099511628211
	h ^= uint64(v >> 8)
	h *= 1099511628211
	return h
}

func verifyKAT() bool {
	// 2x2 known test vector checking header magic, BE dimensions, alpha premul, and 2x2 box downsample.
	gStraight[0] = color.NRGBA64{R: 0xFFFF, G: 0x8000, B: 0x0000, A: 0xFFFF} // opaque
	gStraight[1] = color.NRGBA64{R: 0xFFFF, G: 0x0000, B: 0xFFFF, A: 0x8000} // ~50% alpha
	gStraight[2] = color.NRGBA64{R: 0x1234, G: 0x5678, B: 0x9ABC, A: 0x0000} // fully transparent -> 0,0,0,0
	gStraight[3] = color.NRGBA64{R: 0x4000, G: 0x8000, B: 0xC000, A: 0x4000} // ~25% alpha

	sz := EncodeFarbfeld(gEncoded[:], 2, 2, gStraight[:4])
	if sz != 16+4*8 {
		return false
	}

	// Exact header verification: "farbfeld" + 0x00000002 + 0x00000002
	expectedHdr := [16]byte{'f', 'a', 'r', 'b', 'f', 'e', 'l', 'd', 0, 0, 0, 2, 0, 0, 0, 2}
	for i := 0; i < 16; i++ {
		if gEncoded[i] != expectedHdr[i] {
			return false
		}
	}
	// Pixel 2 (offset 16 + 16 = 32) must have R=G=B=A=0 after alpha premultiplication
	for i := 32; i < 40; i++ {
		if gEncoded[i] != 0 {
			return false
		}
	}

	w, h, ok := DecodeFarbfeld(gEncoded[:sz], gDecoded[:4])
	if !ok || w != 2 || h != 2 {
		return false
	}
	if gDecoded[0].R != 0xFFFF || gDecoded[0].G != 0x8000 || gDecoded[0].A != 0xFFFF {
		return false
	}
	if gDecoded[1].R != 0x8000 || gDecoded[1].G != 0 || gDecoded[1].B != 0x8000 {
		return false
	}

	dw, dh := Downsample2x2(gDecoded[:4], 2, 2, gDown[:1])
	if dw != 1 || dh != 1 {
		return false
	}
	UnpremulBuffer(gDown[:1], gUnpremul[:1], 1)
	return gUnpremul[0].A == gDown[0].A
}

func synthesizeTestImage(w, h, round uint32) {
	seed := uint64(0x9E3779B97F4A7C15) ^ (uint64(round) * 0xBF58476D1CE4E5B9)
	cx := int32(w / 2)
	cy := int32(h / 2)
	for y := uint32(0); y < h; y++ {
		dy := int32(y) - cy
		for x := uint32(0); x < w; x++ {
			dx := int32(x) - cx
			seed ^= seed << 13
			seed ^= seed >> 7
			seed ^= seed << 17

			idx := int(y*w + x)
			dist := uint32(dx*dx + dy*dy)
			r := uint16(((x * 65535) / (w - 1)) ^ uint32((seed>>8)&0x3FF))
			g := uint16(((y * 65535) / (h - 1)) ^ uint32((seed>>20)&0x3FF))
			b := uint16((((x ^ y) + round*17) * 1027) & 0xFFFF)
			var a uint16
			switch (x/8 + y/8 + round) & 3 {
			case 0:
				a = 0xFFFF
			case 1:
				a = uint16(0xFFFF - ((dist * 37) & 0x7FFF))
			case 2:
				a = uint16((x*1023 + y*511) & 0xFFFF)
			default:
				a = 0
			}
			gStraight[idx] = color.NRGBA64{R: r, G: g, B: b, A: a}
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	dims := [4][2]uint32{
		{64, 64},
		{48, 32},
		{32, 48},
		{64, 40},
	}

	var hash uint64 = 14695981039346656037
	for round := uint32(0); round < 8; round++ {
		d := dims[round&3]
		w, h := d[0], d[1]
		synthesizeTestImage(w, h, round)

		encLen := EncodeFarbfeld(gEncoded[:], w, h, gStraight[:int(w*h)])
		if encLen <= 0 {
			return 0xDEAD0002
		}
		hash = fnv1a64Bytes(hash, gEncoded[:encLen])

		dw0, dh0, ok := DecodeFarbfeld(gEncoded[:encLen], gDecoded[:int(w*h)])
		if !ok || dw0 != w || dh0 != h {
			return 0xDEAD0003
		}

		dw, dh := Downsample2x2(gDecoded[:int(w*h)], w, h, gDown[:int((w/2)*(h/2))])
		downLen := EncodePremulFarbfeld(gDownBytes[:], dw, dh, gDown[:int(dw*dh)])
		if downLen <= 0 {
			return 0xDEAD0004
		}
		hash = fnv1a64Bytes(hash, gDownBytes[:downLen])

		UnpremulBuffer(gDown[:int(dw*dh)], gUnpremul[:int(dw*dh)], int(dw*dh))
		for i := 0; i < int(dw*dh); i += 7 {
			p := gUnpremul[i]
			hash = fnv1a64U16(hash, p.R)
			hash = fnv1a64U16(hash, p.G)
			hash = fnv1a64U16(hash, p.B)
			hash = fnv1a64U16(hash, p.A)
		}
	}
	return hash
}

func main() {}

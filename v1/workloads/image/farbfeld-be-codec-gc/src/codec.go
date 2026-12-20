package main

import (
	"encoding/binary"
	"image/color"
)

const FarbfeldHeaderSize = 16

var farbfeldMagic = [8]byte{'f', 'a', 'r', 'b', 'f', 'e', 'l', 'd'}

// PremulChannel converts a straight 16-bit color channel into alpha-premultiplied 16-bit.
func PremulChannel(c, a uint16) uint16 {
	if a == 0 {
		return 0
	}
	if a == 0xFFFF {
		return c
	}
	return uint16((uint32(c)*uint32(a) + 0x7FFF) / 0xFFFF)
}

// UnpremulChannel recovers a straight 16-bit channel from an alpha-premultiplied value.
func UnpremulChannel(c, a uint16) uint16 {
	if a == 0 {
		return 0
	}
	if a == 0xFFFF {
		return c
	}
	v := (uint32(c)*0xFFFF + uint32(a)/2) / uint32(a)
	if v > 0xFFFF {
		return 0xFFFF
	}
	return uint16(v)
}

// PremulPixel converts a straight NRGBA64 pixel to premultiplied RGBA64.
func PremulPixel(p color.NRGBA64) color.RGBA64 {
	return color.RGBA64{
		R: PremulChannel(p.R, p.A),
		G: PremulChannel(p.G, p.A),
		B: PremulChannel(p.B, p.A),
		A: p.A,
	}
}

// EncodeFarbfeld packs straight 16-bit RGBA pixels into big-endian premultiplied farbfeld bytes.
func EncodeFarbfeld(dst []byte, width, height uint32, pixels []color.NRGBA64) int {
	n := int(width) * int(height)
	need := FarbfeldHeaderSize + n*8
	if len(dst) < need || len(pixels) < n {
		return -1
	}

	copy(dst[:8], farbfeldMagic[:])
	binary.BigEndian.PutUint32(dst[8:12], width)
	binary.BigEndian.PutUint32(dst[12:16], height)

	off := FarbfeldHeaderSize
	for i := 0; i < n; i++ {
		pm := PremulPixel(pixels[i])
		binary.BigEndian.PutUint16(dst[off:off+2], pm.R)
		binary.BigEndian.PutUint16(dst[off+2:off+4], pm.G)
		binary.BigEndian.PutUint16(dst[off+4:off+6], pm.B)
		binary.BigEndian.PutUint16(dst[off+6:off+8], pm.A)
		off += 8
	}
	return need
}

// EncodePremulFarbfeld writes already-premultiplied 16-bit RGBA64 pixels into a farbfeld stream.
func EncodePremulFarbfeld(dst []byte, width, height uint32, pixels []color.RGBA64) int {
	n := int(width) * int(height)
	need := FarbfeldHeaderSize + n*8
	if len(dst) < need || len(pixels) < n {
		return -1
	}

	copy(dst[:8], farbfeldMagic[:])
	binary.BigEndian.PutUint32(dst[8:12], width)
	binary.BigEndian.PutUint32(dst[12:16], height)

	off := FarbfeldHeaderSize
	for i := 0; i < n; i++ {
		p := pixels[i]
		binary.BigEndian.PutUint16(dst[off:off+2], p.R)
		binary.BigEndian.PutUint16(dst[off+2:off+4], p.G)
		binary.BigEndian.PutUint16(dst[off+4:off+6], p.B)
		binary.BigEndian.PutUint16(dst[off+6:off+8], p.A)
		off += 8
	}
	return need
}

// DecodeFarbfeld validates a farbfeld stream and unpacks big-endian RGBA64 pixels.
func DecodeFarbfeld(src []byte, out []color.RGBA64) (uint32, uint32, bool) {
	if len(src) < FarbfeldHeaderSize {
		return 0, 0, false
	}
	for i := 0; i < 8; i++ {
		if src[i] != farbfeldMagic[i] {
			return 0, 0, false
		}
	}
	w := binary.BigEndian.Uint32(src[8:12])
	h := binary.BigEndian.Uint32(src[12:16])
	if w == 0 || h == 0 {
		return 0, 0, false
	}
	n := int(w) * int(h)
	if len(src) < FarbfeldHeaderSize+n*8 || len(out) < n {
		return 0, 0, false
	}

	off := FarbfeldHeaderSize
	for i := 0; i < n; i++ {
		out[i] = color.RGBA64{
			R: binary.BigEndian.Uint16(src[off : off+2]),
			G: binary.BigEndian.Uint16(src[off+2 : off+4]),
			B: binary.BigEndian.Uint16(src[off+4 : off+6]),
			A: binary.BigEndian.Uint16(src[off+6 : off+8]),
		}
		off += 8
	}
	return w, h, true
}

// Downsample2x2 performs a 2x2 box filter in premultiplied 16-bit linear space.
func Downsample2x2(src []color.RGBA64, w, h uint32, dst []color.RGBA64) (uint32, uint32) {
	dw := w >> 1
	dh := h >> 1
	if dw == 0 || dh == 0 {
		return 0, 0
	}
	stride := int(w)
	dStride := int(dw)
	for y := 0; y < int(dh); y++ {
		sy := y * 2
		row0 := sy * stride
		row1 := (sy + 1) * stride
		dRow := y * dStride
		for x := 0; x < dStride; x++ {
			sx := x * 2
			p00 := src[row0+sx]
			p10 := src[row0+sx+1]
			p01 := src[row1+sx]
			p11 := src[row1+sx+1]
			dst[dRow+x] = color.RGBA64{
				R: uint16((uint32(p00.R) + uint32(p10.R) + uint32(p01.R) + uint32(p11.R) + 2) >> 2),
				G: uint16((uint32(p00.G) + uint32(p10.G) + uint32(p01.G) + uint32(p11.G) + 2) >> 2),
				B: uint16((uint32(p00.B) + uint32(p10.B) + uint32(p01.B) + uint32(p11.B) + 2) >> 2),
				A: uint16((uint32(p00.A) + uint32(p10.A) + uint32(p01.A) + uint32(p11.A) + 2) >> 2),
			}
		}
	}
	return dw, dh
}

// UnpremulBuffer recovers straight NRGBA64 pixels from decoded premultiplied RGBA64 pixels.
func UnpremulBuffer(src []color.RGBA64, dst []color.NRGBA64, count int) {
	for i := 0; i < count; i++ {
		p := src[i]
		dst[i] = color.NRGBA64{
			R: UnpremulChannel(p.R, p.A),
			G: UnpremulChannel(p.G, p.A),
			B: UnpremulChannel(p.B, p.A),
			A: p.A,
		}
	}
}

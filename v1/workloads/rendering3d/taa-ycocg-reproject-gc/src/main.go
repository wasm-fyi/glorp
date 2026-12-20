package main

import (
	"encoding/binary"
	"hash/crc32"
)

var (
	gFrame    FrameGBuf
	gHistory  [NumPixels][3]float32
	gResolved [NumPixels][3]float32
	gOutBytes [NumPixels * 4]byte
)

//go:wasmexport benchmark
func benchmark() uint32 {
	// Zero-init buffers so repeated calls in same instance are 100% idempotent
	for i := 0; i < NumPixels; i++ {
		gHistory[i] = [3]float32{}
		gResolved[i] = [3]float32{}
	}

	var totalClipped uint32
	var totalDelta float32

	for f := 0; f < NumFrames; f++ {
		renderJitteredFrame(f, &gFrame)
		clipped, delta := resolveTAAFrame(f, &gFrame, &gHistory, &gResolved)
		totalClipped += clipped
		totalDelta += delta
	}

	// Verify YCoCg variance clipping actively fired on moving sphere edges
	if totalClipped < 100 {
		return 0xDEAD0001
	}

	// Quantize resolved HDR/linear buffer to RGBA8 with sign-extended / clamped packing
	for i := 0; i < NumPixels; i++ {
		p := i * 4
		for c := 0; c < 3; c++ {
			v := clampF(gResolved[i][c], 0.0, 1.0) * 255.0
			q := int16(int32(v + 0.5))
			if q < 0 {
				q = 0
			} else if q > 255 {
				q = 255
			}
			gOutBytes[p+c] = byte(q)
		}
		gOutBytes[p+3] = 255
	}

	// Pack telemetry using encoding/binary + IEEE CRC-32
	var tail [8]byte
	binary.LittleEndian.PutUint32(tail[0:4], totalClipped)
	binary.LittleEndian.PutUint32(tail[4:8], uint32(int32(totalDelta*100.0)))

	c0 := crc32.ChecksumIEEE(gOutBytes[:])
	c1 := crc32.Update(c0, crc32.IEEETable, tail[:])
	return c1
}

func main() {}

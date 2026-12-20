package main

import (
	"encoding/binary"
	"hash/crc32"
)

var (
	gFrame     YUVFrame
	gStageCopy [FrameW * FrameH]uint8
	gDigestBuf [16]byte
)

//go:wasmexport benchmark
func benchmark() uint32 {
	var acc uint32 = 0x811c9dc5
	for pass := int32(0); pass < 4; pass++ {
		synthesizeBlockedFrame(&gFrame, pass)
		// Preserve pre-filtered copy via bulk-memory copy for edge-preservation metric
		copy(gStageCopy[:], gFrame.Y[:])

		deblockFrame(&gFrame, (pass&1)*2, -1)

		// Compute boundary smoothness metric on filtered Y and pack summary
		var diffSum uint32
		for i := 0; i < FrameW*FrameH; i++ {
			d := int32(int8(int16(gFrame.Y[i]) - int16(gStageCopy[i])))
			if d < 0 {
				d = -d
			}
			diffSum += uint32(d)
		}

		cY := crc32.ChecksumIEEE(gFrame.Y[:])
		cCb := crc32.ChecksumIEEE(gFrame.Cb[:])
		cCr := crc32.ChecksumIEEE(gFrame.Cr[:])
		binary.LittleEndian.PutUint32(gDigestBuf[0:4], cY)
		binary.LittleEndian.PutUint32(gDigestBuf[4:8], cCb)
		binary.LittleEndian.PutUint32(gDigestBuf[8:12], cCr)
		binary.LittleEndian.PutUint32(gDigestBuf[12:16], diffSum)
		acc ^= crc32.ChecksumIEEE(gDigestBuf[:])
		acc = (acc << 7) | (acc >> 25)
	}
	return acc
}

func main() {}

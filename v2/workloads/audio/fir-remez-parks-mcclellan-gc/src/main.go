package main

import (
	"encoding/binary"
	"hash/crc32"
	"math"
)

const totalFrames = 2048

var (
	gRemez   RemezScratch
	gFirLow  FirSymmetric128x4
	gFirMid  FirSymmetric128x4
	gDry     [totalFrames][4]float32
	gLowOut  [totalFrames][4]float32
	gMidOut  [totalFrames][4]float32
	gPcmBuf  [totalFrames*8 + firHalfTaps*4]byte
)

func synthBroadband(dst [][4]float32) {
	const sr = 48000.0
	for i := 0; i < len(dst); i++ {
		t := float64(i) / sr
		// Swept chirp from 200 Hz to 18 kHz across the frame
		chirpFreq := 200.0 + 17800.0*(float64(i)/float64(len(dst)))
		chirp := 0.55 * math.Sin(2.0*math.Pi*chirpFreq*t*0.5)
		// Sub-band fundamental + stopband tone
		bass := 0.35 * math.Sin(2.0*math.Pi*330.0*t)
		highTone := 0.30 * math.Sin(2.0*math.Pi*14500.0*t)
		impulse := 0.0
		if (i & 255) == 0 {
			impulse = 0.6
		}
		for ch := 0; ch < 4; ch++ {
			phaseOff := float64(ch) * 0.25
			dst[i][ch] = float32(chirp*(1.0-0.1*phaseOff) + bass + highTone + impulse)
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint32 {
	// 1. Design two 128-tap Parks-McClellan equiripple filters
	delta1 := DesignParksMcClellan128(0.16, 0.21, 1.0, 2.0, &gRemez, &gFirLow.halfTaps)
	delta2 := DesignParksMcClellan128(0.30, 0.36, 1.0, 1.5, &gRemez, &gFirMid.halfTaps)

	gFirLow.Reset()
	gFirMid.Reset()

	// 2. Synthesize broadband 4-channel chirp + impulse test audio
	synthBroadband(gDry[:])

	// 3. Apply 128-tap linear-phase folded-symmetry FIR filters
	gFirLow.ProcessBlock(gDry[:], gLowOut[:])
	gFirMid.ProcessBlock(gDry[:], gMidOut[:])

	// 4. Quantize difference (band-limited residual) + lowpass output to saturating PCM16
	pos := 0
	for i := 0; i < totalFrames; i++ {
		for ch := 0; ch < 4; ch++ {
			diff := gMidOut[i][ch] - gLowOut[i][ch]
			scaled := diff * 16384.0
			if scaled > 32767.0 {
				scaled = 32767.0
			} else if scaled < -32768.0 {
				scaled = -32768.0
			}
			// Saturating float-to-int cast
			q := int16(int32(scaled))
			binary.LittleEndian.PutUint16(gPcmBuf[pos:pos+2], uint16(q))
			pos += 2
		}
	}

	// Include quantized symmetric filter half-taps in checksum
	for k := 0; k < firHalfTaps; k++ {
		q := int32(gFirLow.halfTaps[k] * 100000.0)
		binary.LittleEndian.PutUint32(gPcmBuf[pos:pos+4], uint32(q))
		pos += 4
	}

	crc := crc32.ChecksumIEEE(gPcmBuf[:pos])
	rippleQ := uint32(int32((delta1 + delta2) * 100000.0))
	return crc ^ rippleQ
}

func main() {}

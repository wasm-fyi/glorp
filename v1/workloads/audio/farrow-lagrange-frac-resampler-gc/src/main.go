package main

import (
	"encoding/binary"
	"hash/crc32"
	"math"
)

const (
	inFrames  = 4096
	outFrames = 3600
)

var (
	gInput     [inFrames][4]float32
	gOutput    [outFrames][4]float32
	gStageCopy [outFrames][4]float32
	gPcmBytes  [outFrames * 8]byte
	gResampler FarrowResampler4
)

func synthInput() {
	freqs := [4]float64{220.0, 329.63, 440.0, 659.25}
	const sr = 44100.0
	for i := 0; i < inFrames; i++ {
		t := float64(i) / sr
		// Swept chirp modulation
		sweep := 1.0 + 0.35*(float64(i)/float64(inFrames))
		for ch := 0; ch < 4; ch++ {
			ph := 2.0 * math.Pi * freqs[ch] * sweep * t
			gInput[i][ch] = float32(0.65*math.Sin(ph) + 0.25*math.Sin(2.0*ph+0.3))
		}
	}
}

//go:wasmexport benchmark
func benchmark() uint32 {
	synthInput()
	gResampler.Reset()

	// Clear output staging buffer
	for i := 0; i < outFrames; i++ {
		gOutput[i] = [4]float32{}
	}

	// Pass 1: 44.1 kHz -> 48 kHz base ratio (0.91875) + varispeed sweep
	n1 := gResampler.ResampleVariable(gInput[:], gOutput[:], 44100.0/48000.0, 0.24)

	// Bulk-copy pass 1 output into gStageCopy and run pass 2 back toward ~44.1 kHz
	copy(gStageCopy[:n1], gOutput[:n1])
	gResampler.Reset()
	n2 := gResampler.ResampleVariable(gStageCopy[:n1], gOutput[:], 48000.0/44100.0, 0.12)

	// Quantize to clamped 16-bit PCM little-endian bytes and compute IEEE CRC-32
	bytePos := 0
	for i := 0; i < n2; i++ {
		for ch := 0; ch < 4; ch++ {
			v := gOutput[i][ch] * 16384.0
			if v > 32767.0 {
				v = 32767.0
			} else if v < -32768.0 {
				v = -32768.0
			}
			binary.LittleEndian.PutUint16(gPcmBytes[bytePos:bytePos+2], uint16(int16(int32(v))))
			bytePos += 2
		}
	}

	return crc32.ChecksumIEEE(gPcmBytes[:bytePos]) ^ uint32(n1*131+n2)
}

func main() {}

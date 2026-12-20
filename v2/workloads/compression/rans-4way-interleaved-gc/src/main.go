package main

import (
	"encoding/binary"
	"hash/crc32"
	"math/bits"
)

const (
	ransProbBits = 12
	ransProbSum  = 1 << ransProbBits // 4096
	ransLower    = 1 << 16           // 65536
	maxInputLen  = 16384
	maxWordsLen  = 32768
)

type ransTables struct {
	freq     [256]uint16
	cum      [256]uint16
	slotSym  [ransProbSum]uint8
	slotFreq [ransProbSum]uint16
	slotBias [ransProbSum]uint16
}

var (
	gInput   [maxInputLen]byte
	gDecoded [maxInputLen]byte
	gWords   [maxWordsLen]uint16
	gStream  [maxWordsLen * 2 + 1024]byte
	gTables  ransTables
)

func buildFrequencyTables(data []byte, t *ransTables) {
	var hist [256]uint32
	for i := 0; i < len(data); i++ {
		hist[data[i]]++
	}

	total := uint32(len(data))
	var scaledSum uint32
	maxSym := 0
	var maxFreq uint16

	for s := 0; s < 256; s++ {
		if hist[s] == 0 {
			t.freq[s] = 0
			continue
		}
		f := uint32((uint64(hist[s]) * ransProbSum) / uint64(total))
		if f == 0 {
			f = 1
		}
		t.freq[s] = uint16(f)
		scaledSum += f
		if t.freq[s] > maxFreq {
			maxFreq = t.freq[s]
			maxSym = s
		}
	}

	// Adjust largest symbol to hit exact ransProbSum (4096)
	if scaledSum < ransProbSum {
		t.freq[maxSym] += uint16(ransProbSum - scaledSum)
	} else if scaledSum > ransProbSum {
		excess := scaledSum - ransProbSum
		if uint32(t.freq[maxSym]) > excess+1 {
			t.freq[maxSym] -= uint16(excess)
		} else {
			for s := 0; s < 256 && excess > 0; s++ {
				if t.freq[s] > 1 {
					take := uint32(t.freq[s] - 1)
					if take > excess {
						take = excess
					}
					t.freq[s] -= uint16(take)
					excess -= take
				}
			}
		}
	}

	var cum uint16
	for s := 0; s < 256; s++ {
		t.cum[s] = cum
		f := t.freq[s]
		for k := uint16(0); k < f; k++ {
			slot := cum + k
			t.slotSym[slot] = uint8(s)
			t.slotFreq[slot] = f
			t.slotBias[slot] = cum
		}
		cum += f
	}
}

func encodeRans4Way(data []byte, t *ransTables) ([4]uint32, int) {
	var state [4]uint32
	for k := 0; k < 4; k++ {
		state[k] = ransLower
	}

	wordPos := maxWordsLen
	n := len(data)

	// Encode backwards in 4-lane interleaved order
	for i := n - 1; i >= 0; i-- {
		lane := i & 3
		sym := data[i]
		f := uint32(t.freq[sym])
		c := uint32(t.cum[sym])
		x := state[lane]
		xMaxHi := uint32(ransLower>>ransProbBits) * f
		for (x >> 16) >= xMaxHi {
			wordPos--
			gWords[wordPos] = uint16(x & 0xFFFF)
			x >>= 16
		}
		state[lane] = ((x / f) << ransProbBits) + (x % f) + c
	}

	return state, wordPos
}

func decodeRans4Way(state [4]uint32, wordPos int, n int, t *ransTables, out []byte) int {
	wp := wordPos
	// Decode 4-lane batches when aligned
	i := 0
	for ; i+4 <= n; i += 4 {
		var slots [4]uint32
		var syms [4]uint8
		var freqs [4]uint32
		var biases [4]uint32

		for k := 0; k < 4; k++ {
			s := state[k] & (ransProbSum - 1)
			slots[k] = s
			syms[k] = t.slotSym[s]
			freqs[k] = uint32(t.slotFreq[s])
			biases[k] = uint32(t.slotBias[s])
		}

		// 4-lane state update
		for k := 0; k < 4; k++ {
			state[k] = freqs[k]*(state[k]>>ransProbBits) + slots[k] - biases[k]
			out[i+k] = syms[k]
		}

		for k := 0; k < 4; k++ {
			if state[k] < ransLower {
				state[k] = (state[k] << 16) | uint32(gWords[wp])
				wp++
			}
		}
	}

	for ; i < n; i++ {
		lane := i & 3
		slot := state[lane] & (ransProbSum - 1)
		out[i] = t.slotSym[slot]
		state[lane] = uint32(t.slotFreq[slot])*(state[lane]>>ransProbBits) + slot - uint32(t.slotBias[slot])
		if state[lane] < ransLower {
			state[lane] = (state[lane] << 16) | uint32(gWords[wp])
			wp++
		}
	}
	return wp
}

func generateCorpus(n int, variant int) {
	rng := uint32(0x9E3779B9) ^ (uint32(variant) * 0x85EBCA6B)
	for i := 0; i < n; i++ {
		rng ^= rng << 13
		rng ^= rng >> 17
		rng ^= rng << 5
		if variant == 0 {
			// Skewed geometric / Zipf-like byte distribution
			lz := bits.LeadingZeros32(rng | 1)
			gInput[i] = byte((lz * 5) + int((rng>>24)&3))
		} else if variant == 1 {
			// Structured ASCII-like JSON/log token distribution
			sel := rng & 31
			if sel < 10 {
				gInput[i] = 'a' + byte(sel)
			} else if sel < 18 {
				gInput[i] = '0' + byte(sel-10)
			} else if sel < 24 {
				gInput[i] = ' '
			} else {
				gInput[i] = byte('{' + (sel & 3))
			}
		} else {
			// Smooth sensor delta bytes clustered near zero
			d := int32((i*3)&63) - 32 + int32(rng&7) - 3
			gInput[i] = byte(uint32(d) & 0xFF)
		}
	}
}

func vectorMixerHash(buf []byte) uint64 {
	// 4-lane accumulator encouraging simd128 vectorization in TinyGo LLVM backend
	var acc [4]uint32
	acc[0] = 0x13579BDF
	acc[1] = 0x2468ACE0
	acc[2] = 0xCAFEBABE
	acc[3] = 0x811C9DC5

	n := len(buf) &^ 15
	for i := 0; i < n; i += 16 {
		for k := 0; k < 4; k++ {
			v := binary.LittleEndian.Uint32(buf[i+k*4:])
			acc[k] = (acc[k] ^ v) * 16777619
			acc[k] = bits.RotateLeft32(acc[k], 7)
		}
	}
	res := uint64(acc[0]) ^ (uint64(acc[1]) << 16) ^ (uint64(acc[2]) << 32) ^ (uint64(acc[3]) << 48)
	for i := n; i < len(buf); i++ {
		res = (res ^ uint64(buf[i])) * 1099511628211
	}
	return res
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var h uint64 = 14695981039346656037
	const corpusLen = 12288

	for variant := 0; variant < 3; variant++ {
		generateCorpus(corpusLen, variant)
		buildFrequencyTables(gInput[:corpusLen], &gTables)

		finalStates, wordPos := encodeRans4Way(gInput[:corpusLen], &gTables)
		wordCount := maxWordsLen - wordPos

		// Serialize header + final 4 states + 16-bit word stream into gStream
		off := 0
		for k := 0; k < 4; k++ {
			binary.LittleEndian.PutUint32(gStream[off:], finalStates[k])
			off += 4
		}
		for w := 0; w < wordCount; w++ {
			binary.LittleEndian.PutUint16(gStream[off:], gWords[wordPos+w])
			off += 2
		}

		streamCRC := crc32.ChecksumIEEE(gStream[:off])
		h = (h ^ uint64(wordCount)) * 1099511628211
		h = (h ^ uint64(streamCRC)) * 1099511628211

		endPos := decodeRans4Way(finalStates, wordPos, corpusLen, &gTables, gDecoded[:corpusLen])
		if endPos != maxWordsLen {
			return 0xDEAD0001
		}

		for i := 0; i < corpusLen; i++ {
			if gDecoded[i] != gInput[i] {
				return 0xDEAD0002
			}
		}

		h ^= vectorMixerHash(gDecoded[:corpusLen])
		h *= 1099511628211
	}

	return h
}

func main() {}

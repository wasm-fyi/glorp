package main

import "math/bits"

const (
	MaxN          = 8192
	MaxLowWords   = 2048 // enough for up to 16 lower bits * 8192
	MaxHighWords  = 512  // 32768 bits of unary upper gaps
	SelectSample  = 64   // sample every 64 ones / zeros
	MaxSamples    = 512
)

type EliasFano struct {
	N           uint32
	Universe    uint64
	LowerBits   uint32
	LowerMask   uint64
	LowWordLen  uint32
	HighBitLen  uint32
	HighWordLen uint32

	LowWords  [MaxLowWords]uint64
	HighWords [MaxHighWords]uint64

	Select1    [MaxSamples]uint32
	Select1Len uint32
	Select0    [MaxSamples]uint32
	Select0Len uint32
}

func (ef *EliasFano) Reset() {
	ef.N = 0
	ef.Universe = 0
	ef.LowerBits = 0
	ef.LowerMask = 0
	ef.LowWordLen = 0
	ef.HighBitLen = 0
	ef.HighWordLen = 0
	ef.Select1Len = 0
	ef.Select0Len = 0
}

func (ef *EliasFano) Build(seq []uint64) {
	ef.Reset()
	n := uint32(len(seq))
	if n == 0 {
		return
	}
	ef.N = n
	u := seq[n-1] + 1
	ef.Universe = u

	// Choose L = floor(log2(U / N))
	ratio := u / uint64(n)
	l := uint32(0)
	if ratio > 1 {
		l = uint32(bits.Len64(ratio) - 1)
	}
	if l > 16 {
		l = 16
	}
	ef.LowerBits = l
	if l == 0 {
		ef.LowerMask = 0
	} else {
		ef.LowerMask = (uint64(1) << l) - 1
	}

	lowTotalBits := uint32(n) * l
	ef.LowWordLen = (lowTotalBits + 63) / 64
	for i := uint32(0); i < ef.LowWordLen; i++ {
		ef.LowWords[i] = 0
	}

	maxHigh := uint32(seq[n-1] >> l)
	ef.HighBitLen = maxHigh + n + 1
	ef.HighWordLen = (ef.HighBitLen + 63) / 64
	for i := uint32(0); i < ef.HighWordLen; i++ {
		ef.HighWords[i] = 0
	}

	// Encode lower bits and unary-gap upper bits
	for i := uint32(0); i < n; i++ {
		v := seq[i]
		if l > 0 {
			lo := v & ef.LowerMask
			bitPos := i * l
			wIdx := bitPos >> 6
			off := bitPos & 63
			ef.LowWords[wIdx] |= lo << off
			if off+l > 64 {
				ef.LowWords[wIdx+1] |= lo >> (64 - off)
			}
		}
		hiPos := uint32(v>>l) + i
		ef.HighWords[hiPos>>6] |= uint64(1) << (hiPos & 63)
	}

	// Build sampled select1 and select0 tables over HighWords
	ones := uint32(0)
	zeros := uint32(0)
	for wIdx := uint32(0); wIdx < ef.HighWordLen; wIdx++ {
		w := ef.HighWords[wIdx]
		validBits := uint32(64)
		if (wIdx+1)*64 > ef.HighBitLen {
			validBits = ef.HighBitLen - wIdx*64
		}
		for b := uint32(0); b < validBits; b++ {
			pos := wIdx*64 + b
			if (w & (uint64(1) << b)) != 0 {
				if ones%SelectSample == 0 && ef.Select1Len < MaxSamples {
					ef.Select1[ef.Select1Len] = pos
					ef.Select1Len++
				}
				ones++
			} else {
				if zeros%SelectSample == 0 && ef.Select0Len < MaxSamples {
					ef.Select0[ef.Select0Len] = pos
					ef.Select0Len++
				}
				zeros++
			}
		}
	}
}

func (ef *EliasFano) getLow(i uint32) uint64 {
	if ef.LowerBits == 0 {
		return 0
	}
	bitPos := i * ef.LowerBits
	wIdx := bitPos >> 6
	off := bitPos & 63
	v := ef.LowWords[wIdx] >> off
	if off+ef.LowerBits > 64 {
		v |= ef.LowWords[wIdx+1] << (64 - off)
	}
	return v & ef.LowerMask
}

func select1InWord(w uint64, k uint32) uint32 {
	for {
		tz := uint32(bits.TrailingZeros64(w))
		if k == 0 {
			return tz
		}
		w &= w - 1
		k--
	}
}

func (ef *EliasFano) select1(rank uint32) uint32 {
	sampleIdx := rank / SelectSample
	pos := ef.Select1[sampleIdx]
	rem := rank - sampleIdx*SelectSample
	if rem == 0 {
		return pos
	}

	wIdx := pos >> 6
	bitOff := pos & 63
	// Mask off bits <= pos in the starting word (start from bitOff + 1)
	w := ef.HighWords[wIdx] & (uint64(0xFFFFFFFFFFFFFFFE) << bitOff)
	for {
		cnt := uint32(bits.OnesCount64(w))
		if rem < cnt {
			return wIdx*64 + select1InWord(w, rem)
		}
		rem -= cnt
		wIdx++
		w = ef.HighWords[wIdx]
	}
}

func (ef *EliasFano) select0(rank uint32) uint32 {
	sampleIdx := rank / SelectSample
	pos := ef.Select0[sampleIdx]
	rem := rank - sampleIdx*SelectSample
	if rem == 0 {
		return pos
	}

	wIdx := pos >> 6
	bitOff := pos & 63
	w := (^ef.HighWords[wIdx]) & (uint64(0xFFFFFFFFFFFFFFFE) << bitOff)
	for {
		cnt := uint32(bits.OnesCount64(w))
		if rem < cnt {
			return wIdx*64 + select1InWord(w, rem)
		}
		rem -= cnt
		wIdx++
		w = ^ef.HighWords[wIdx]
	}
}

func (ef *EliasFano) Access(i uint32) uint64 {
	pos1 := ef.select1(i)
	hi := uint64(pos1 - i)
	return (hi << ef.LowerBits) | ef.getLow(i)
}

func (ef *EliasFano) NextGEQ(target uint64) (uint32, uint64, bool) {
	if ef.N == 0 {
		return 0, 0, false
	}
	if target >= ef.Universe {
		return 0, 0, false
	}
	hiTarget := uint32(target >> ef.LowerBits)
	var pos uint32
	var rank1 uint32
	if hiTarget == 0 {
		pos = 0
		rank1 = 0
	} else {
		pos0 := ef.select0(hiTarget - 1)
		pos = pos0 + 1
		rank1 = pos - hiTarget
	}

	if rank1 >= ef.N {
		return 0, 0, false
	}

	// Scan 1-bits from bit position `pos` forward in HighWords
	wIdx := pos >> 6
	w := ef.HighWords[wIdx] & (uint64(0xFFFFFFFFFFFFFFFF) << (pos & 63))
	loTarget := target & ef.LowerMask

	for rank1 < ef.N {
		for w == 0 {
			wIdx++
			w = ef.HighWords[wIdx]
		}
		b := uint32(bits.TrailingZeros64(w))
		w &= w - 1
		bitPos := wIdx*64 + b
		hi := bitPos - rank1
		if hi > hiTarget {
			val := (uint64(hi) << ef.LowerBits) | ef.getLow(rank1)
			return rank1, val, true
		}
		lo := ef.getLow(rank1)
		if lo >= loTarget {
			val := (uint64(hi) << ef.LowerBits) | lo
			return rank1, val, true
		}
		rank1++
	}
	return 0, 0, false
}

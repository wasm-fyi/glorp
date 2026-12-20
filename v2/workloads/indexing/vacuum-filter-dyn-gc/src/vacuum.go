package main

const (
	numBuckets  = 2048 // 2048 * 4 = 8192 slots
	bucketMask  = numBuckets - 1
	maxKicks    = 500
	stashCap    = 16
	bitWordsCap = (numBuckets*44 + 63) / 64 + 2
)

type stashItem struct {
	bucket uint32
	fp     uint16
	used   bool
}

type VacuumFilter struct {
	// Bit-packed array of 44-bit semi-sorted buckets (11 bits/slot).
	words   [bitWordsCap]uint64
	altLen  [4]uint32
	stash   [stashCap]stashItem
	count   uint32
	kicks   uint64
	rng     uint64
}

func (vf *VacuumFilter) Reset(seed uint64) {
	for i := range vf.words {
		vf.words[i] = 0
	}
	for i := range vf.stash {
		vf.stash[i] = stashItem{}
	}
	// Localized alternate ranges (powers of 2 dividing numBuckets):
	// 25% full-range for global load balancing, 75% localized for cache locality.
	vf.altLen = [4]uint32{numBuckets, 256, 64, 16}
	vf.count = 0
	vf.kicks = 0
	vf.rng = seed | 1
}

func (vf *VacuumFilter) readBucket(idx uint32) [4]uint16 {
	bitPos := uint64(idx) * 44
	wordIdx := bitPos >> 6
	bitOff := uint(bitPos & 63)
	raw := vf.words[wordIdx] >> bitOff
	if bitOff > 20 {
		raw |= vf.words[wordIdx+1] << (64 - bitOff)
	}
	return unpackBucket44(raw & ((1 << 44) - 1))
}

func (vf *VacuumFilter) writeBucket(idx uint32, slots [4]uint16) {
	val := packBucket44(slots)
	bitPos := uint64(idx) * 44
	wordIdx := bitPos >> 6
	bitOff := uint(bitPos & 63)
	mask := uint64((1 << 44) - 1)
	vf.words[wordIdx] = (vf.words[wordIdx] &^ (mask << bitOff)) | (val << bitOff)
	if bitOff > 20 {
		hiBits := 64 - bitOff
		hiMask := mask >> hiBits
		vf.words[wordIdx+1] = (vf.words[wordIdx+1] &^ hiMask) | (val >> hiBits)
	}
}

func hash64(x uint64) uint64 {
	x ^= x >> 30
	x *= 0xBF58476D1CE4E5B9
	x ^= x >> 27
	x *= 0x94D049BB133111EB
	return x ^ (x >> 31)
}

func fingerprint12(h uint64) uint16 {
	// 12-bit non-zero fingerprint in [1..4095]
	fp := uint16((h >> 52) & 0xFFF)
	if fp == 0 {
		fp = 1
	}
	return fp
}

func (vf *VacuumFilter) indexAndFP(key uint64) (uint32, uint16) {
	h := hash64(key ^ 0x9E3779B97F4A7C15)
	b := uint32(h) & bucketMask
	fp := fingerprint12(h)
	return b, fp
}

func (vf *VacuumFilter) altBucket(b uint32, fp uint16) uint32 {
	l := vf.altLen[fp&3]
	h := uint32(hash64(uint64(fp)*0x517CC1B727220A95))
	delta := h & (l - 1)
	if delta == 0 {
		delta = 1
	}
	return (b ^ delta) & bucketMask
}

func bucketContains(slots [4]uint16, fp uint16) bool {
	return slots[0] == fp || slots[1] == fp || slots[2] == fp || slots[3] == fp
}

func bucketInsertEmpty(slots *[4]uint16, fp uint16) bool {
	for i := 0; i < 4; i++ {
		if slots[i] == 0 {
			slots[i] = fp
			return true
		}
	}
	return false
}

func bucketHasEmpty(slots [4]uint16) bool {
	return slots[0] == 0
}

func (vf *VacuumFilter) Lookup(key uint64) bool {
	b1, fp := vf.indexAndFP(key)
	if bucketContains(vf.readBucket(b1), fp) {
		return true
	}
	b2 := vf.altBucket(b1, fp)
	if bucketContains(vf.readBucket(b2), fp) {
		return true
	}
	for i := 0; i < stashCap; i++ {
		if vf.stash[i].used && vf.stash[i].fp == fp && (vf.stash[i].bucket == b1 || vf.stash[i].bucket == b2) {
			return true
		}
	}
	return false
}

func (vf *VacuumFilter) Delete(key uint64) bool {
	b1, fp := vf.indexAndFP(key)
	s1 := vf.readBucket(b1)
	for i := 0; i < 4; i++ {
		if s1[i] == fp {
			s1[i] = 0
			vf.writeBucket(b1, s1)
			vf.count--
			return true
		}
	}
	b2 := vf.altBucket(b1, fp)
	s2 := vf.readBucket(b2)
	for i := 0; i < 4; i++ {
		if s2[i] == fp {
			s2[i] = 0
			vf.writeBucket(b2, s2)
			vf.count--
			return true
		}
	}
	for i := 0; i < stashCap; i++ {
		if vf.stash[i].used && vf.stash[i].fp == fp && (vf.stash[i].bucket == b1 || vf.stash[i].bucket == b2) {
			vf.stash[i].used = false
			vf.count--
			return true
		}
	}
	return false
}

func (vf *VacuumFilter) nextRand() uint32 {
	vf.rng ^= vf.rng << 13
	vf.rng ^= vf.rng >> 7
	vf.rng ^= vf.rng << 17
	return uint32(vf.rng)
}

func (vf *VacuumFilter) Insert(key uint64) bool {
	b1, fp := vf.indexAndFP(key)
	s1 := vf.readBucket(b1)
	if bucketInsertEmpty(&s1, fp) {
		vf.writeBucket(b1, s1)
		vf.count++
		return true
	}
	b2 := vf.altBucket(b1, fp)
	s2 := vf.readBucket(b2)
	if bucketInsertEmpty(&s2, fp) {
		vf.writeBucket(b2, s2)
		vf.count++
		return true
	}

	// Localized alternate-range eviction loop with 1-step empty-slot lookahead.
	curB := b1
	if (vf.nextRand() & 1) == 1 {
		curB = b2
	}
	curFP := fp

	for kick := 0; kick < maxKicks; kick++ {
		vf.kicks++
		curSlots := vf.readBucket(curB)
		// 1-step lookahead: pick a victim whose alternate bucket has an empty slot.
		victimIdx := -1
		for i := 0; i < 4; i++ {
			alt := vf.altBucket(curB, curSlots[i])
			altSlots := vf.readBucket(alt)
			if bucketHasEmpty(altSlots) {
				victimIdx = i
				break
			}
		}
		if victimIdx >= 0 {
			evicted := curSlots[victimIdx]
			curSlots[victimIdx] = curFP
			vf.writeBucket(curB, curSlots)
			alt := vf.altBucket(curB, evicted)
			altSlots := vf.readBucket(alt)
			bucketInsertEmpty(&altSlots, evicted)
			vf.writeBucket(alt, altSlots)
			vf.count++
			return true
		}
		// Otherwise swap with a pseudo-random slot and advance to its alternate bucket.
		slotIdx := int(vf.nextRand() & 3)
		evicted := curSlots[slotIdx]
		curSlots[slotIdx] = curFP
		vf.writeBucket(curB, curSlots)
		curFP = evicted
		curB = vf.altBucket(curB, curFP)
	}

	for i := 0; i < stashCap; i++ {
		if !vf.stash[i].used {
			vf.stash[i] = stashItem{bucket: curB, fp: curFP, used: true}
			vf.count++
			return true
		}
	}
	return false
}

package main

import (
	"encoding/binary"
	"math/bits"
)

const (
	NumBuckets = 1024 // 1024 * 4 = 4096 slots
	BucketMask = NumBuckets - 1
	MaxTableCap = 3600 // ~88% max load factor
)

type Bucket4 struct {
	Keys     [4]uint32
	Payloads [4]uint32
	Tags     [4]uint8
	PSL      [4]uint8
	OccMask  uint8
	_pad     [3]uint8
}

type RobinHood4Table struct {
	Buckets   [NumBuckets]Bucket4
	Count     uint32
	MaxPSL    uint8
	Steals    uint32
	ProbeHits uint32
	TagReject uint32
}

func (t *RobinHood4Table) Reset() {
	for i := 0; i < NumBuckets; i++ {
		t.Buckets[i] = Bucket4{}
	}
	t.Count = 0
	t.MaxPSL = 0
	t.Steals = 0
	t.ProbeHits = 0
	t.TagReject = 0
}

func hashKey32(key uint32) (bucket uint32, tag uint8) {
	var buf [4]byte
	binary.LittleEndian.PutUint32(buf[:], key)
	// Finalizer mix inspired by xxHash/Murmur3
	h := uint32(buf[0]) | (uint32(buf[1]) << 8) | (uint32(buf[2]) << 16) | (uint32(buf[3]) << 24)
	h ^= h >> 16
	h *= 0x85ebca6b
	h ^= h >> 13
	h *= 0xc2b2ae35
	h ^= h >> 16
	bucket = h & BucketMask
	tag = uint8((h >> 24) | 1) // non-zero 8-bit tag
	return bucket, tag
}

// probeBucket4Way compares all 4 candidate slots in a bucket simultaneously using
// branchless 4-lane tag + key matching suitable for SIMD128 lowering.
func probeBucket4Way(b *Bucket4, key uint32, tag uint8) (uint32, bool) {
	var laneMatch [4]uint32
	occ := uint32(b.OccMask)
	for i := 0; i < 4; i++ {
		var mTag uint32
		if b.Tags[i] == tag {
			mTag = 1
		}
		var mKey uint32
		if b.Keys[i] == key {
			mKey = 1
		}
		mOcc := (occ >> uint(i)) & 1
		laneMatch[i] = mTag & mKey & mOcc
	}
	mask := laneMatch[0] | (laneMatch[1] << 1) | (laneMatch[2] << 2) | (laneMatch[3] << 3)
	if mask == 0 {
		return 0, false
	}
	idx := bits.TrailingZeros32(mask)
	return b.Payloads[idx], true
}

func (t *RobinHood4Table) Upsert(key, payload uint32) bool {
	bucketIdx, tag := hashKey32(key)
	d := uint8(0)
	curKey := key
	curPay := payload
	curTag := tag

	for step := 0; step < NumBuckets; step++ {
		b := &t.Buckets[(bucketIdx+uint32(step))&BucketMask]

		// First check if key already exists in this bucket (only while inserting original key)
		if curKey == key && curTag == tag {
			for i := 0; i < 4; i++ {
				if ((b.OccMask >> uint(i)) & 1) != 0 && b.Tags[i] == curTag && b.Keys[i] == curKey {
					b.Payloads[i] = curPay
					return false
				}
			}
		}

		if (b.OccMask & 0x0F) != 0x0F {
			slot := bits.TrailingZeros8(^b.OccMask & 0x0F)
			b.Keys[slot] = curKey
			b.Payloads[slot] = curPay
			b.Tags[slot] = curTag
			b.PSL[slot] = d
			b.OccMask |= 1 << uint(slot)
			if d > t.MaxPSL {
				t.MaxPSL = d
			}
			t.Count++
			return true
		}

		// Bucket full: find minimum-PSL victim for Robin Hood variance capping
		minIdx := 0
		minPSL := b.PSL[0]
		for i := 1; i < 4; i++ {
			if b.PSL[i] < minPSL {
				minPSL = b.PSL[i]
				minIdx = i
			}
		}

		if d > minPSL {
			t.Steals++
			tmpKey := b.Keys[minIdx]
			tmpPay := b.Payloads[minIdx]
			tmpTag := b.Tags[minIdx]
			tmpPSL := b.PSL[minIdx]

			b.Keys[minIdx] = curKey
			b.Payloads[minIdx] = curPay
			b.Tags[minIdx] = curTag
			b.PSL[minIdx] = d
			if d > t.MaxPSL {
				t.MaxPSL = d
			}

			curKey = tmpKey
			curPay = tmpPay
			curTag = tmpTag
			d = tmpPSL + 1
		} else {
			d++
		}
	}
	return false
}

func (t *RobinHood4Table) Lookup(key uint32) (uint32, bool) {
	bucketIdx, tag := hashKey32(key)
	limit := uint32(t.MaxPSL)
	for d := uint32(0); d <= limit; d++ {
		b := &t.Buckets[(bucketIdx+d)&BucketMask]
		// Quick tag bitfilter before full check
		var anyTag uint8
		for i := 0; i < 4; i++ {
			if ((b.OccMask>>uint(i))&1) != 0 && b.Tags[i] == tag {
				anyTag = 1
			}
		}
		if anyTag != 0 {
			if val, ok := probeBucket4Way(b, key, tag); ok {
				t.ProbeHits++
				return val, true
			}
		} else {
			t.TagReject++
		}
		if (b.OccMask & 0x0F) != 0x0F {
			return 0, false
		}
	}
	return 0, false
}

// ProbeBatch4 evaluates 4 join probe keys in lockstep against the hash table.
func (t *RobinHood4Table) ProbeBatch4(keys [4]uint32) ([4]uint32, uint8) {
	var out [4]uint32
	var hitMask uint8
	for lane := 0; lane < 4; lane++ {
		if v, ok := t.Lookup(keys[lane]); ok {
			out[lane] = v
			hitMask |= 1 << uint(lane)
		}
	}
	return out, hitMask
}

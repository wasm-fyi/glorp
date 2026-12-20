package main

import (
	"encoding/binary"
	"math/bits"
)

const (
	NumBuckets  = 512 // 512 * 4 = 2048 bucket slots
	BucketMask  = NumBuckets - 1
	StashCap    = 16
	BfsQueueCap = 512
	MaxBfsDepth = 6
)

type CuckooBucket struct {
	Keys [4]uint64
	Vals [4]uint64
	Occ  uint8
	_pad [7]uint8
}

type StashEntry struct {
	Key uint64
	Val uint64
}

type BfsNode struct {
	Bucket uint16
	Slot   uint8
	Depth  uint8
	Parent int16
}

type CuckooTable struct {
	Buckets    [NumBuckets]CuckooBucket
	Stash      [StashCap]StashEntry
	StashCount uint8
	Count      uint32
	Evictions  uint32
	BfsRuns    uint32
	MaxDepth   uint8
	StashAdds  uint32
	Promotes   uint32
}

var (
	gBfsQueue [BfsQueueCap]BfsNode
	gVisited  [NumBuckets / 64]uint64
)

func (t *CuckooTable) Reset() {
	for i := 0; i < NumBuckets; i++ {
		t.Buckets[i] = CuckooBucket{}
	}
	for i := 0; i < StashCap; i++ {
		t.Stash[i] = StashEntry{}
	}
	t.StashCount = 0
	t.Count = 0
	t.Evictions = 0
	t.BfsRuns = 0
	t.MaxDepth = 0
	t.StashAdds = 0
	t.Promotes = 0
}

func hashBuckets(key uint64) (uint16, uint16) {
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], key)
	x := binary.LittleEndian.Uint64(buf[:])

	h1 := x ^ (x >> 30)
	h1 *= 0xbf58476d1ce4e5b9
	h1 ^= h1 >> 27
	h1 *= 0x94d049bb133111eb
	h1 ^= h1 >> 31

	h2 := (x ^ 0x517cc1b727220a95) * 0x9e3779b97f4a7c15
	h2 ^= h2 >> 29
	h2 *= 0xd6e8feb86659fd93
	h2 ^= h2 >> 32

	b1 := uint16(h1 & BucketMask)
	b2 := uint16(h2 & BucketMask)
	if b2 == b1 {
		b2 = (b1 ^ 0x15B) & BucketMask
	}
	return b1, b2
}

func otherBucket(key uint64, cur uint16) uint16 {
	b1, b2 := hashBuckets(key)
	if cur == b1 {
		return b2
	}
	return b1
}

func (t *CuckooTable) Lookup(key uint64) (uint64, bool) {
	b1, b2 := hashBuckets(key)

	bk1 := &t.Buckets[b1]
	for s := 0; s < 4; s++ {
		if ((bk1.Occ >> uint(s)) & 1) != 0 && bk1.Keys[s] == key {
			return bk1.Vals[s], true
		}
	}

	bk2 := &t.Buckets[b2]
	for s := 0; s < 4; s++ {
		if ((bk2.Occ >> uint(s)) & 1) != 0 && bk2.Keys[s] == key {
			return bk2.Vals[s], true
		}
	}

	for i := 0; i < int(t.StashCount); i++ {
		if t.Stash[i].Key == key {
			return t.Stash[i].Val, true
		}
	}
	return 0, false
}

func isVisited(b uint16) bool {
	return ((gVisited[b>>6] >> (b & 63)) & 1) != 0
}

func markVisited(b uint16) {
	gVisited[b>>6] |= 1 << (b & 63)
}

func (t *CuckooTable) bfsEvictAndInsert(b1, b2 uint16, key, val uint64) bool {
	t.BfsRuns++
	for i := 0; i < len(gVisited); i++ {
		gVisited[i] = 0
	}
	markVisited(b1)
	markVisited(b2)

	head := 0
	tail := 0
	for s := uint8(0); s < 4; s++ {
		gBfsQueue[tail] = BfsNode{Bucket: b1, Slot: s, Depth: 1, Parent: -1}
		tail++
	}
	for s := uint8(0); s < 4; s++ {
		gBfsQueue[tail] = BfsNode{Bucket: b2, Slot: s, Depth: 1, Parent: -1}
		tail++
	}

	for head < tail {
		curIdx := head
		cur := gBfsQueue[curIdx]
		head++

		evictKey := t.Buckets[cur.Bucket].Keys[cur.Slot]
		alt := otherBucket(evictKey, cur.Bucket)

		altBk := &t.Buckets[alt]
		if (altBk.Occ & 0x0F) != 0x0F {
			freeSlot := uint8(bits.TrailingZeros8(^altBk.Occ & 0x0F))

			// Reconstruct shortest eviction chain back to root
			var chain [MaxBfsDepth + 2]BfsNode
			chainLen := 0
			walk := curIdx
			for walk >= 0 && chainLen < len(chain) {
				chain[chainLen] = gBfsQueue[walk]
				chainLen++
				walk = int(gBfsQueue[walk].Parent)
			}

			// Shift last element into altBk[freeSlot]
			tailNode := chain[0]
			altBk.Keys[freeSlot] = t.Buckets[tailNode.Bucket].Keys[tailNode.Slot]
			altBk.Vals[freeSlot] = t.Buckets[tailNode.Bucket].Vals[tailNode.Slot]
			altBk.Occ |= 1 << freeSlot

			// Shift intermediate elements backward along chain
			for i := 0; i+1 < chainLen; i++ {
				dst := chain[i]
				src := chain[i+1]
				t.Buckets[dst.Bucket].Keys[dst.Slot] = t.Buckets[src.Bucket].Keys[src.Slot]
				t.Buckets[dst.Bucket].Vals[dst.Slot] = t.Buckets[src.Bucket].Vals[src.Slot]
			}

			// Place new (key, val) in freed root slot
			rootNode := chain[chainLen-1]
			t.Buckets[rootNode.Bucket].Keys[rootNode.Slot] = key
			t.Buckets[rootNode.Bucket].Vals[rootNode.Slot] = val

			t.Evictions += uint32(chainLen)
			if cur.Depth > t.MaxDepth {
				t.MaxDepth = cur.Depth
			}
			t.Count++
			return true
		}

		if cur.Depth < MaxBfsDepth && !isVisited(alt) {
			markVisited(alt)
			if tail+4 <= BfsQueueCap {
				for s := uint8(0); s < 4; s++ {
					gBfsQueue[tail] = BfsNode{
						Bucket: alt,
						Slot:   s,
						Depth:  cur.Depth + 1,
						Parent: int16(curIdx),
					}
					tail++
				}
			}
		}
	}

	// Place in overflow stash
	if int(t.StashCount) < StashCap {
		t.Stash[t.StashCount] = StashEntry{Key: key, Val: val}
		t.StashCount++
		t.StashAdds++
		t.Count++
		return true
	}
	return false
}

func (t *CuckooTable) Insert(key, val uint64) bool {
	b1, b2 := hashBuckets(key)

	// Update existing if present in b1, b2, or stash
	bk1 := &t.Buckets[b1]
	for s := 0; s < 4; s++ {
		if ((bk1.Occ >> uint(s)) & 1) != 0 && bk1.Keys[s] == key {
			bk1.Vals[s] = val
			return true
		}
	}
	bk2 := &t.Buckets[b2]
	for s := 0; s < 4; s++ {
		if ((bk2.Occ >> uint(s)) & 1) != 0 && bk2.Keys[s] == key {
			bk2.Vals[s] = val
			return true
		}
	}
	for i := 0; i < int(t.StashCount); i++ {
		if t.Stash[i].Key == key {
			t.Stash[i].Val = val
			return true
		}
	}

	if (bk1.Occ & 0x0F) != 0x0F {
		slot := bits.TrailingZeros8(^bk1.Occ & 0x0F)
		bk1.Keys[slot] = key
		bk1.Vals[slot] = val
		bk1.Occ |= 1 << uint(slot)
		t.Count++
		return true
	}
	if (bk2.Occ & 0x0F) != 0x0F {
		slot := bits.TrailingZeros8(^bk2.Occ & 0x0F)
		bk2.Keys[slot] = key
		bk2.Vals[slot] = val
		bk2.Occ |= 1 << uint(slot)
		t.Count++
		return true
	}

	return t.bfsEvictAndInsert(b1, b2, key, val)
}

func (t *CuckooTable) promoteStashInto(bucket uint16, slot uint8) {
	for i := 0; i < int(t.StashCount); i++ {
		sb1, sb2 := hashBuckets(t.Stash[i].Key)
		if sb1 == bucket || sb2 == bucket {
			t.Buckets[bucket].Keys[slot] = t.Stash[i].Key
			t.Buckets[bucket].Vals[slot] = t.Stash[i].Val
			t.Buckets[bucket].Occ |= 1 << slot
			last := int(t.StashCount) - 1
			if i != last {
				t.Stash[i] = t.Stash[last]
			}
			t.StashCount--
			t.Promotes++
			return
		}
	}
}

func (t *CuckooTable) Delete(key uint64) bool {
	b1, b2 := hashBuckets(key)

	bk1 := &t.Buckets[b1]
	for s := uint8(0); s < 4; s++ {
		if ((bk1.Occ >> s) & 1) != 0 && bk1.Keys[s] == key {
			bk1.Occ &^= 1 << s
			t.Count--
			if t.StashCount > 0 {
				t.promoteStashInto(b1, s)
			}
			return true
		}
	}

	bk2 := &t.Buckets[b2]
	for s := uint8(0); s < 4; s++ {
		if ((bk2.Occ >> s) & 1) != 0 && bk2.Keys[s] == key {
			bk2.Occ &^= 1 << s
			t.Count--
			if t.StashCount > 0 {
				t.promoteStashInto(b2, s)
			}
			return true
		}
	}

	for i := 0; i < int(t.StashCount); i++ {
		if t.Stash[i].Key == key {
			last := int(t.StashCount) - 1
			if i != last {
				t.Stash[i] = t.Stash[last]
			}
			t.StashCount--
			t.Count--
			return true
		}
	}
	return false
}

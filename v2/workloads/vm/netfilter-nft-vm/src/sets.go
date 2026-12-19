package main

type SetEntry struct {
	Occupied bool
	Key      uint64
	Val      uint32
}

type NftSet struct {
	Mask    uint32
	Entries []SetEntry
}

func NewNftSet(pow2Size int) *NftSet {
	n := 1 << pow2Size
	return &NftSet{
		Mask:    uint32(n - 1),
		Entries: make([]SetEntry, n),
	}
}

func mixKey64(k uint64) uint32 {
	k ^= k >> 33
	k *= 0xff51afd7ed558ccd
	k ^= k >> 33
	k *= 0xc4ceb9fe1a85ec53
	return uint32(k ^ (k >> 32))
}

func (s *NftSet) Insert(key uint64, val uint32) {
	idx := mixKey64(key) & s.Mask
	for {
		e := &s.Entries[idx]
		if !e.Occupied || e.Key == key {
			e.Occupied = true
			e.Key = key
			e.Val = val
			return
		}
		idx = (idx + 1) & s.Mask
	}
}

func (s *NftSet) Lookup(key uint64) (uint32, bool) {
	idx := mixKey64(key) & s.Mask
	for probe := uint32(0); probe <= s.Mask; probe++ {
		e := &s.Entries[idx]
		if !e.Occupied {
			return 0, false
		}
		if e.Key == key {
			return e.Val, true
		}
		idx = (idx + 1) & s.Mask
	}
	return 0, false
}

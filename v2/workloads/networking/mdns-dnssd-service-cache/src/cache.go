package main

import (
	"container/heap"
	"encoding/binary"
	"hash/fnv"
	"math"
)

type CacheEntry struct {
	Key        string
	RR         DnsRR
	InsertedMs uint64
	ExpiresMs  uint64
	HeapIdx    int
	RefreshMask uint8
}

type ttlMinHeap []*CacheEntry

func (h ttlMinHeap) Len() int { return len(h) }
func (h ttlMinHeap) Less(i, j int) bool {
	if h[i].ExpiresMs != h[j].ExpiresMs {
		return h[i].ExpiresMs < h[j].ExpiresMs
	}
	return h[i].Key < h[j].Key
}
func (h ttlMinHeap) Swap(i, j int) {
	h[i], h[j] = h[j], h[i]
	h[i].HeapIdx = i
	h[j].HeapIdx = j
}
func (h *ttlMinHeap) Push(x any) {
	e := x.(*CacheEntry)
	e.HeapIdx = len(*h)
	*h = append(*h, e)
}
func (h *ttlMinHeap) Pop() any {
	old := *h
	n := len(old)
	e := old[n-1]
	old[n-1] = nil
	e.HeapIdx = -1
	*h = old[:n-1]
	return e
}

type MdnsCache struct {
	entries map[string]*CacheEntry
	byName  map[string][]*CacheEntry
	ttlHeap ttlMinHeap
	evicted uint32
	refreshed uint32
	suppressed uint32
}

func NewMdnsCache() *MdnsCache {
	c := &MdnsCache{
		entries: make(map[string]*CacheEntry, 128),
		byName:  make(map[string][]*CacheEntry, 64),
		ttlHeap: make(ttlMinHeap, 0, 128),
	}
	heap.Init(&c.ttlHeap)
	return c
}

func makeCacheKey(rr DnsRR) string {
	h := fnv.New64a()
	h.Write([]byte(rr.Name))
	var tb [2]byte
	binary.BigEndian.PutUint16(tb[:], rr.Type)
	h.Write(tb[:])
	if rr.Type == rrTypePTR || rr.Type == rrTypeSRV {
		h.Write([]byte(rr.Target))
	} else {
		h.Write(rr.RData)
	}
	var sum [8]byte
	binary.BigEndian.PutUint64(sum[:], h.Sum64())
	return rr.Name + "#" + string(sum[:])
}

func (c *MdnsCache) Upsert(rr DnsRR, nowMs uint64) {
	// If cache-flush is set and record is unique (A/AAAA/SRV/TXT), flush stale records of same name+type.
	if rr.CacheFlush && rr.Type != rrTypePTR {
		list := c.byName[rr.Name]
		for _, old := range list {
			if old.RR.Type == rr.Type && old.ExpiresMs > nowMs+1000 {
				old.ExpiresMs = nowMs + 1000
				heap.Fix(&c.ttlHeap, old.HeapIdx)
			}
		}
	}

	key := makeCacheKey(rr)
	// RFC 6762 Section 10.1: TTL=0 goodbye packet keeps record for 1 second before eviction.
	var ttlMs uint64
	if rr.TTL == 0 {
		ttlMs = 1000
	} else {
		ttlMs = uint64(rr.TTL) * 1000
	}

	if existing, ok := c.entries[key]; ok {
		existing.RR = rr
		existing.InsertedMs = nowMs
		existing.ExpiresMs = nowMs + ttlMs
		existing.RefreshMask = 0
		heap.Fix(&c.ttlHeap, existing.HeapIdx)
		c.refreshed++
		return
	}

	entry := &CacheEntry{
		Key:        key,
		RR:         rr,
		InsertedMs: nowMs,
		ExpiresMs:  nowMs + ttlMs,
	}
	c.entries[key] = entry
	c.byName[rr.Name] = append(c.byName[rr.Name], entry)
	heap.Push(&c.ttlHeap, entry)
}

func (c *MdnsCache) AdvanceTime(nowMs uint64) (dueRefreshes uint32) {
	for c.ttlHeap.Len() > 0 {
		top := c.ttlHeap[0]
		if top.ExpiresMs > nowMs {
			break
		}
		heap.Pop(&c.ttlHeap)
		delete(c.entries, top.Key)
		list := c.byName[top.RR.Name]
		for i, item := range list {
			if item == top {
				list[i] = list[len(list)-1]
				c.byName[top.RR.Name] = list[:len(list)-1]
				break
			}
		}
		c.evicted++
	}

	// RFC 6762 Section 5.2: check 80%, 85%, 90%, 95% TTL refresh marks using float-to-int thresholds.
	for _, e := range c.ttlHeap {
		if e.RR.TTL == 0 || e.ExpiresMs <= e.InsertedMs {
			continue
		}
		span := float64(e.ExpiresMs - e.InsertedMs)
		elapsed := float64(nowMs - e.InsertedMs)
		pct := int32(math.Floor((elapsed / span) * 100.0))
		if pct >= 80 && (e.RefreshMask&1) == 0 {
			e.RefreshMask |= 1
			dueRefreshes++
		} else if pct >= 90 && (e.RefreshMask&2) == 0 {
			e.RefreshMask |= 2
			dueRefreshes++
		}
	}
	return dueRefreshes
}

func (c *MdnsCache) Lookup(name string, rtype uint16, nowMs uint64) []DnsRR {
	list := c.byName[name]
	out := make([]DnsRR, 0, len(list))
	for _, e := range list {
		if e.ExpiresMs <= nowMs {
			continue
		}
		if rtype == rrTypeANY || e.RR.Type == rtype {
			remSec := uint32((e.ExpiresMs - nowMs) / 1000)
			rr := e.RR
			rr.TTL = remSec
			out = append(out, rr)
		}
	}
	return out
}

// KnownAnswerSuppressed checks RFC 6762 Section 7.1 known-answer suppression (>= 50% remaining TTL).
func (c *MdnsCache) KnownAnswerSuppressed(cand DnsRR, known []DnsRR) bool {
	for _, k := range known {
		if k.Name == cand.Name && k.Type == cand.Type && k.Target == cand.Target {
			if k.TTL*2 >= cand.TTL {
				c.suppressed++
				return true
			}
		}
	}
	return false
}

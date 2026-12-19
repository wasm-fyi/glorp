package main

import (
	"crypto/sha256"
	"encoding/binary"
	"sort"
)

type Dot struct {
	Actor uint32
	Seq   uint64
}

type ClockEntry struct {
	Actor uint32
	Seq   uint64
}

type CausalRelation int8

const (
	RelEqual CausalRelation = iota
	RelBefore
	RelAfter
	RelConcurrent
)

// CausalContext tracks contiguous actor sequence bounds plus sparse out-of-order dots.
type CausalContext struct {
	Entries []ClockEntry
	Dots    []Dot
}

func (c *CausalContext) Reset() {
	c.Entries = c.Entries[:0]
	c.Dots = c.Dots[:0]
}

func (c *CausalContext) Clone() CausalContext {
	out := CausalContext{
		Entries: make([]ClockEntry, len(c.Entries)),
		Dots:    make([]Dot, len(c.Dots)),
	}
	copy(out.Entries, c.Entries)
	copy(out.Dots, c.Dots)
	return out
}

func (c *CausalContext) findEntry(actor uint32) (int, bool) {
	idx := sort.Search(len(c.Entries), func(i int) bool {
		return c.Entries[i].Actor >= actor
	})
	if idx < len(c.Entries) && c.Entries[idx].Actor == actor {
		return idx, true
	}
	return idx, false
}

func (c *CausalContext) MaxSeq(actor uint32) uint64 {
	if idx, ok := c.findEntry(actor); ok {
		return c.Entries[idx].Seq
	}
	return 0
}

func (c *CausalContext) Contains(d Dot) bool {
	if d.Seq == 0 {
		return true
	}
	if idx, ok := c.findEntry(d.Actor); ok {
		if d.Seq <= c.Entries[idx].Seq {
			return true
		}
	}
	dIdx := sort.Search(len(c.Dots), func(i int) bool {
		if c.Dots[i].Actor != d.Actor {
			return c.Dots[i].Actor > d.Actor
		}
		return c.Dots[i].Seq >= d.Seq
	})
	return dIdx < len(c.Dots) && c.Dots[dIdx] == d
}

// Compact absorbs any sparse dots that have become contiguous with Entries.
func (c *CausalContext) Compact() {
	if len(c.Dots) == 0 {
		return
	}
	sort.Slice(c.Dots, func(i, j int) bool {
		if c.Dots[i].Actor != c.Dots[j].Actor {
			return c.Dots[i].Actor < c.Dots[j].Actor
		}
		return c.Dots[i].Seq < c.Dots[j].Seq
	})

	kept := c.Dots[:0]
	for i := 0; i < len(c.Dots); i++ {
		d := c.Dots[i]
		if i > 0 && c.Dots[i-1] == d {
			continue
		}
		idx, ok := c.findEntry(d.Actor)
		if !ok {
			if d.Seq == 1 {
				c.Entries = append(c.Entries, ClockEntry{})
				copy(c.Entries[idx+1:], c.Entries[idx:])
				c.Entries[idx] = ClockEntry{Actor: d.Actor, Seq: 1}
				continue
			}
			kept = append(kept, d)
			continue
		}
		if d.Seq <= c.Entries[idx].Seq {
			continue
		}
		if d.Seq == c.Entries[idx].Seq+1 {
			c.Entries[idx].Seq = d.Seq
			continue
		}
		kept = append(kept, d)
	}
	c.Dots = kept
}

func (c *CausalContext) AddDot(d Dot) {
	if d.Seq == 0 || c.Contains(d) {
		return
	}
	idx, ok := c.findEntry(d.Actor)
	if ok && d.Seq == c.Entries[idx].Seq+1 {
		c.Entries[idx].Seq = d.Seq
		c.Compact()
		return
	}
	if !ok && d.Seq == 1 {
		c.Entries = append(c.Entries, ClockEntry{})
		copy(c.Entries[idx+1:], c.Entries[idx:])
		c.Entries[idx] = ClockEntry{Actor: d.Actor, Seq: 1}
		c.Compact()
		return
	}
	c.Dots = append(c.Dots, d)
	c.Compact()
}

func (c *CausalContext) Merge(other CausalContext) {
	merged := make([]ClockEntry, 0, len(c.Entries)+len(other.Entries))
	i, j := 0, 0
	for i < len(c.Entries) && j < len(other.Entries) {
		a, b := c.Entries[i], other.Entries[j]
		if a.Actor < b.Actor {
			merged = append(merged, a)
			i++
		} else if b.Actor < a.Actor {
			merged = append(merged, b)
			j++
		} else {
			seq := a.Seq
			if b.Seq > seq {
				seq = b.Seq
			}
			merged = append(merged, ClockEntry{Actor: a.Actor, Seq: seq})
			i++
			j++
		}
	}
	for i < len(c.Entries) {
		merged = append(merged, c.Entries[i])
		i++
	}
	for j < len(other.Entries) {
		merged = append(merged, other.Entries[j])
		j++
	}
	c.Entries = merged
	if len(other.Dots) > 0 {
		c.Dots = append(c.Dots, other.Dots...)
	}
	c.Compact()
}

// CompareClocks compares two contiguous sorted vector clocks.
func CompareClocks(a, b []ClockEntry) CausalRelation {
	i, j := 0, 0
	aLess, bLess := false, false
	for i < len(a) && j < len(b) {
		if a[i].Actor < b[j].Actor {
			if a[i].Seq > 0 {
				bLess = true
			}
			i++
		} else if b[j].Actor < a[i].Actor {
			if b[j].Seq > 0 {
				aLess = true
			}
			j++
		} else {
			if a[i].Seq < b[j].Seq {
				aLess = true
			} else if a[i].Seq > b[j].Seq {
				bLess = true
			}
			i++
			j++
		}
		if aLess && bLess {
			return RelConcurrent
		}
	}
	for i < len(a) {
		if a[i].Seq > 0 {
			bLess = true
		}
		i++
	}
	for j < len(b) {
		if b[j].Seq > 0 {
			aLess = true
		}
		j++
	}
	if aLess && bLess {
		return RelConcurrent
	}
	if aLess {
		return RelBefore
	}
	if bLess {
		return RelAfter
	}
	return RelEqual
}

type Sibling struct {
	Dot       Dot
	ValueHash [32]byte
	Replica   int16
	Version   int32
}

type DVVSet struct {
	Context  CausalContext
	Siblings []Sibling
}

func (s *DVVSet) Reset() {
	s.Context.Reset()
	s.Siblings = s.Siblings[:0]
}

func (s *DVVSet) Clone() DVVSet {
	out := DVVSet{
		Context:  s.Context.Clone(),
		Siblings: make([]Sibling, len(s.Siblings)),
	}
	copy(out.Siblings, s.Siblings)
	return out
}

func (s *DVVSet) sortSiblings() {
	sort.Slice(s.Siblings, func(i, j int) bool {
		if s.Siblings[i].Dot.Actor != s.Siblings[j].Dot.Actor {
			return s.Siblings[i].Dot.Actor < s.Siblings[j].Dot.Actor
		}
		return s.Siblings[i].Dot.Seq < s.Siblings[j].Dot.Seq
	})
}

// Sync applies a client write with its observed causal context, pruning dominated ancestors.
func (s *DVVSet) Sync(newSib Sibling, clientCtx CausalContext) (pruned int) {
	if s.Context.Contains(newSib.Dot) {
		return 0
	}
	kept := s.Siblings[:0]
	for _, sib := range s.Siblings {
		if clientCtx.Contains(sib.Dot) {
			pruned++
			continue
		}
		kept = append(kept, sib)
	}
	s.Siblings = append(kept, newSib)
	s.Context.Merge(clientCtx)
	s.Context.AddDot(newSib.Dot)
	s.sortSiblings()
	return pruned
}

// Join performs CRDT join-semilattice anti-entropy merge between two replicas.
func (s *DVVSet) Join(remote *DVVSet) (pruned int) {
	merged := make([]Sibling, 0, len(s.Siblings)+len(remote.Siblings))

	for _, sib := range s.Siblings {
		if !remote.Context.Contains(sib.Dot) || remote.hasSibling(sib.Dot) {
			merged = append(merged, sib)
		} else {
			pruned++
		}
	}
	for _, sib := range remote.Siblings {
		if !s.Context.Contains(sib.Dot) && !containsDotSib(merged, sib.Dot) {
			merged = append(merged, sib)
		}
	}

	s.Siblings = merged
	s.Context.Merge(remote.Context)
	s.sortSiblings()
	return pruned
}

func (s *DVVSet) hasSibling(d Dot) bool {
	return containsDotSib(s.Siblings, d)
}

func containsDotSib(sibs []Sibling, d Dot) bool {
	for _, sib := range sibs {
		if sib.Dot == d {
			return true
		}
	}
	return false
}

func (s *DVVSet) Digest(key uint32) [32]byte {
	var buf [32]byte
	h := sha256.New()
	binary.LittleEndian.PutUint32(buf[:4], key)
	h.Write(buf[:4])

	binary.LittleEndian.PutUint32(buf[:4], uint32(len(s.Context.Entries)))
	h.Write(buf[:4])
	for _, e := range s.Context.Entries {
		binary.LittleEndian.PutUint32(buf[:4], e.Actor)
		binary.LittleEndian.PutUint64(buf[4:12], e.Seq)
		h.Write(buf[:12])
	}

	binary.LittleEndian.PutUint32(buf[:4], uint32(len(s.Context.Dots)))
	h.Write(buf[:4])
	for _, d := range s.Context.Dots {
		binary.LittleEndian.PutUint32(buf[:4], d.Actor)
		binary.LittleEndian.PutUint64(buf[4:12], d.Seq)
		h.Write(buf[:12])
	}

	binary.LittleEndian.PutUint32(buf[:4], uint32(len(s.Siblings)))
	h.Write(buf[:4])
	for _, sib := range s.Siblings {
		binary.LittleEndian.PutUint32(buf[:4], sib.Dot.Actor)
		binary.LittleEndian.PutUint64(buf[4:12], sib.Dot.Seq)
		binary.LittleEndian.PutUint16(buf[12:14], uint16(sib.Replica))
		binary.LittleEndian.PutUint32(buf[14:18], uint32(sib.Version))
		h.Write(buf[:18])
		h.Write(sib.ValueHash[:])
	}

	var out [32]byte
	copy(out[:], h.Sum(nil))
	return out
}

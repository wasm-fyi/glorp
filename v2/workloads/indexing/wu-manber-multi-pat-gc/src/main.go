package main

import (
	"encoding/binary"
	"sort"
)

func bytesEqual(a, b []byte) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

const (
	blockSize  = 2
	shiftSize  = 65536
	hashSlots  = 4096
	hashMask   = hashSlots - 1
	maxPats    = 1024
	patBufCap  = maxPats * 32
	textCap    = 32768
)

type patMeta struct {
	off    uint32
	length uint16
	prefix uint16
	bucket uint16
}

type wmIndex struct {
	shift    [shiftSize]uint8
	hashHead [hashSlots + 1]uint16
	order    [maxPats]uint16
	pats     [maxPats]patMeta
	patData  [patBufCap]byte
	patBytes int
	numPats  int
	minLen   int
}

func (wm *wmIndex) Len() int { return wm.numPats }
func (wm *wmIndex) Swap(i, j int) {
	wm.order[i], wm.order[j] = wm.order[j], wm.order[i]
}
func (wm *wmIndex) Less(i, j int) bool {
	a := &wm.pats[wm.order[i]]
	b := &wm.pats[wm.order[j]]
	if a.bucket != b.bucket {
		return a.bucket < b.bucket
	}
	if a.prefix != b.prefix {
		return a.prefix < b.prefix
	}
	return wm.order[i] < wm.order[j]
}

func blockHash(b0, b1 byte) uint16 {
	v := uint32(b0)*257 + uint32(b1)*65537 + (uint32(b0) << 5) ^ (uint32(b1) << 9)
	v ^= v >> 11
	return uint16(v) & hashMask
}

func (wm *wmIndex) Reset() {
	wm.patBytes = 0
	wm.numPats = 0
	wm.minLen = 0x7FFFFFFF
}

func (wm *wmIndex) AddPattern(p []byte) bool {
	if wm.numPats >= maxPats || len(p) < blockSize || wm.patBytes+len(p) > patBufCap {
		return false
	}
	off := uint32(wm.patBytes)
	copy(wm.patData[off:], p)
	wm.patBytes += len(p)
	pref := (uint16(p[0]) << 8) | uint16(p[1])
	wm.pats[wm.numPats] = patMeta{
		off:    off,
		length: uint16(len(p)),
		prefix: pref,
	}
	wm.order[wm.numPats] = uint16(wm.numPats)
	wm.numPats++
	if len(p) < wm.minLen {
		wm.minLen = len(p)
	}
	return true
}

func (wm *wmIndex) Compile() {
	if wm.numPats == 0 || wm.minLen < blockSize {
		return
	}
	maxShift := uint8(wm.minLen - blockSize + 1)
	if maxShift == 0 {
		maxShift = 1
	}
	for i := 0; i < shiftSize; i++ {
		wm.shift[i] = maxShift
	}
	for i := 0; i <= hashSlots; i++ {
		wm.hashHead[i] = 0
	}

	m := wm.minLen
	for id := 0; id < wm.numPats; id++ {
		pm := &wm.pats[id]
		p := wm.patData[pm.off : pm.off+uint32(m)]
		for j := 0; j <= m-blockSize; j++ {
			blk := (uint16(p[j]) << 8) | uint16(p[j+1])
			d := uint8((m - blockSize) - j)
			if d < wm.shift[blk] {
				wm.shift[blk] = d
			}
		}
		b := blockHash(p[m-2], p[m-1])
		pm.bucket = b
		wm.hashHead[b+1]++
	}

	// Sort pattern IDs by (bucket, prefix, id) using Go stdlib sort.Sort.
	sort.Sort(wm)

	for b := 0; b < hashSlots; b++ {
		wm.hashHead[b+1] += wm.hashHead[b]
	}
}

func (wm *wmIndex) Scan(text []byte) (matches uint64, hash uint64) {
	hash = 14695981039346656037
	m := wm.minLen
	n := len(text)
	if wm.numPats == 0 || n < m {
		return 0, hash
	}

	pos := m - 1
	for pos < n {
		b0, b1 := text[pos-1], text[pos]
		blk := (uint16(b0) << 8) | uint16(b1)
		s := int(wm.shift[blk])
		if s > 0 {
			pos += s
			continue
		}

		candStart := pos - (m - 1)
		textPref := (uint16(text[candStart]) << 8) | uint16(text[candStart+1])
		bucket := blockHash(b0, b1)
		lo := wm.hashHead[bucket]
		hi := wm.hashHead[bucket+1]
		for k := lo; k < hi; k++ {
			id := wm.order[k]
			pm := &wm.pats[id]
			if pm.prefix < textPref {
				continue
			}
			if pm.prefix > textPref {
				break
			}
			plen := int(pm.length)
			if candStart+plen <= n {
				pat := wm.patData[pm.off : pm.off+uint32(plen)]
				if bytesEqual(text[candStart:candStart+plen], pat) {
					matches++
					hash ^= uint64(candStart+1)*0x9E3779B97F4A7C15 ^ uint64(id+1)*0xBF58476D1CE4E5B9
					hash *= 1099511628211
				}
			}
		}
		pos++
	}
	return matches, hash
}

func (wm *wmIndex) ScanNaive(text []byte) (matches uint64, hash uint64) {
	hash = 14695981039346656037
	n := len(text)
	for pos := 0; pos < n; pos++ {
		for id := 0; id < wm.numPats; id++ {
			pm := &wm.pats[id]
			plen := int(pm.length)
			if pos+plen <= n {
				pat := wm.patData[pm.off : pm.off+uint32(plen)]
				if bytesEqual(text[pos:pos+plen], pat) {
					matches++
					hash ^= uint64(pos+1)*0x9E3779B97F4A7C15 ^ uint64(id+1)*0xBF58476D1CE4E5B9
					hash *= 1099511628211
				}
			}
		}
	}
	return matches, hash
}

var (
	wm        wmIndex
	corpus    [textCap]byte
	scratch   [32]byte
	katSample [96]byte
)

func verifyKAT() bool {
	wm.Reset()
	pats := [6]string{"http", "https", "http/1.1", "GET ", "POST", "Authorization"}
	for i := 0; i < 6; i++ {
		copy(scratch[:], pats[i])
		if !wm.AddPattern(scratch[:len(pats[i])]) {
			return false
		}
	}
	wm.Compile()
	const sampleStr = "GET /index.html http/1.1 Host: example.com https://a.b Authorization: Bearer POST /api"
	copy(katSample[:], sampleStr)
	sample := katSample[:len(sampleStr)]
	m1, h1 := wm.Scan(sample)
	m2, h2 := wm.ScanNaive(sample)
	return m1 == 7 && m1 == m2 && h1 == h2
}

func xorshift32(s *uint32) uint32 {
	x := *s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*s = x
	return x
}

func buildWorkloadPatterns() {
	wm.Reset()
	rng := uint32(0xA5A5F00D)
	const alphabet = "abcdefghijklmnopqrstuvwxyz0123456789_/-:."
	prefixes := [8]string{"sys_", "http", "auth", "db_q", "sock", "err_", "pkt_", "cmd_"}
	for i := 0; i < maxPats; i++ {
		plen := 5 + int(xorshift32(&rng)%14)
		if i < 256 {
			// Force dense 4-byte prefix sharing across 256 patterns to stress PREFIX filtering.
			pref := prefixes[i&7]
			copy(scratch[:4], pref)
			for j := 4; j < plen; j++ {
				scratch[j] = alphabet[xorshift32(&rng)%uint32(len(alphabet))]
			}
		} else {
			for j := 0; j < plen; j++ {
				scratch[j] = alphabet[xorshift32(&rng)%uint32(len(alphabet))]
			}
		}
		wm.AddPattern(scratch[:plen])
	}
	wm.Compile()
}

func fillCorpus(regime int) {
	rng := uint32(0x13572468) ^ (uint32(regime) * 0x9E3779B9)
	const alphabet = "abcdefghijklmnopqrstuvwxyz0123456789_/-:. \n"
	for i := 0; i < textCap; i++ {
		if regime == 2 {
			corpus[i] = byte(xorshift32(&rng))
		} else {
			corpus[i] = alphabet[xorshift32(&rng)%uint32(len(alphabet))]
		}
	}
	// Inject known patterns at deterministic offsets.
	stride := 211
	if regime == 1 {
		stride = 97
	}
	for pos := 64; pos < textCap-40; pos += stride {
		pid := int(xorshift32(&rng) % uint32(wm.numPats))
		pm := &wm.pats[pid]
		pat := wm.patData[pm.off : pm.off+uint32(pm.length)]
		copy(corpus[pos:], pat)
		if regime == 1 && pos+32 < textCap {
			// Also inject partial near-miss prefix without matching tail.
			copy(corpus[pos+20:pos+24], pat[:4])
		}
	}
}

func fnvMix64(h, v uint64) uint64 {
	var b [8]byte
	binary.LittleEndian.PutUint64(b[:], v)
	for i := 0; i < 8; i++ {
		h ^= uint64(b[i])
		h *= 1099511628211
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKAT() {
		return 0xDEAD0001
	}

	buildWorkloadPatterns()
	acc := uint64(14695981039346656037)

	for regime := 0; regime < 3; regime++ {
		fillCorpus(regime)
		m, h := wm.Scan(corpus[:])
		// Cross-check first 2048 bytes against naive O(N*P) matcher for exact equivalence.
		mRef, hRef := wm.ScanNaive(corpus[:2048])
		mSub, hSub := wm.Scan(corpus[:2048])
		if mRef != mSub || hRef != hSub {
			return 0xDEAD0010 + uint64(regime)
		}
		if regime < 2 && m < 100 {
			return 0xDEAD0020 + uint64(regime)
		}
		acc = fnvMix64(acc, m)
		acc = fnvMix64(acc, h)
		acc = fnvMix64(acc, mRef)
	}
	return acc
}

func main() {}

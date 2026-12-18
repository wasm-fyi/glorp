package main

const (
	chunkShift = 5
	chunkSize  = 1 << chunkShift // 32 cells per sparse chunk
	chunkMask  = chunkSize - 1
	maxChunks  = 256
	dirBuckets = 512 // power of 2 >= 2 * maxChunks
	blankSym   = byte('_')
)

type chunkDirSlot struct {
	key  int32
	slot int16
	used bool
}

// SparseTape implements an unbounded integer-indexed tape backed by 32-byte sparse chunks.
type SparseTape struct {
	chunks    [maxChunks][chunkSize]byte
	numChunks int
	dir       [dirBuckets]chunkDirSlot
	minPos    int32
	maxPos    int32
	hasWrites bool
}

func (t *SparseTape) Reset() {
	for i := 0; i < dirBuckets; i++ {
		t.dir[i].used = false
	}
	t.numChunks = 0
	t.minPos = 0
	t.maxPos = 0
	t.hasWrites = false
}

func chunkIndex(pos int32) (int32, int) {
	// Arithmetic floor division by 32 for negative and positive coordinates
	c := pos >> chunkShift
	off := int(pos & chunkMask)
	return c, off
}

func (t *SparseTape) findChunk(c int32) int {
	h := uint32(c) * 2654435761
	idx := int(h & (dirBuckets - 1))
	for probe := 0; probe < dirBuckets; probe++ {
		slot := &t.dir[idx]
		if !slot.used {
			return -1
		}
		if slot.key == c {
			return int(slot.slot)
		}
		idx = (idx + 1) & (dirBuckets - 1)
	}
	return -1
}

func (t *SparseTape) allocChunk(c int32) int {
	if t.numChunks >= maxChunks {
		return -1
	}
	id := t.numChunks
	t.numChunks++
	for i := 0; i < chunkSize; i++ {
		t.chunks[id][i] = blankSym
	}

	h := uint32(c) * 2654435761
	idx := int(h & (dirBuckets - 1))
	for probe := 0; probe < dirBuckets; probe++ {
		slot := &t.dir[idx]
		if !slot.used {
			slot.key = c
			slot.slot = int16(id)
			slot.used = true
			return id
		}
		idx = (idx + 1) & (dirBuckets - 1)
	}
	return -1
}

func (t *SparseTape) Read(pos int32) byte {
	c, off := chunkIndex(pos)
	id := t.findChunk(c)
	if id < 0 {
		return blankSym
	}
	return t.chunks[id][off]
}

func (t *SparseTape) Write(pos int32, sym byte) {
	c, off := chunkIndex(pos)
	id := t.findChunk(c)
	if id < 0 {
		if sym == blankSym {
			return
		}
		id = t.allocChunk(c)
		if id < 0 {
			return
		}
	}
	t.chunks[id][off] = sym
	if !t.hasWrites {
		t.minPos = pos
		t.maxPos = pos
		t.hasWrites = true
	} else {
		if pos < t.minPos {
			t.minPos = pos
		}
		if pos > t.maxPos {
			t.maxPos = pos
		}
	}
}

func (t *SparseTape) WriteString(start int32, s string) {
	for i := 0; i < len(s); i++ {
		t.Write(start+int32(i), s[i])
	}
}

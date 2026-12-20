package main

const (
	poolCap  = 512
	tableCap = 1024 // power of 2 >= 2 * poolCap
	tableMsk = tableCap - 1
	nullIdx  = -1
	slotFree = -1
	slotTomb = -2
)

type lruNode struct {
	key   uint64
	val   uint64
	size  uint32
	prev  int32
	next  int32
	inUse bool
}

type tableSlot struct {
	key  uint64
	node int32 // >=0 active node index, -1 empty, -2 tombstone
}

type LRUCache struct {
	nodes       [poolCap]lruNode
	freeStack   [poolCap]int32
	freeTop     int32
	table       [tableCap]tableSlot
	tombstones  int32
	head        int32
	tail        int32
	maxEntries  int32
	maxBytes    uint32
	count       int32
	usedBytes   uint32
	hits        uint32
	misses      uint32
	evictions   uint32
	byteEvicts  uint32
}

func hashKey64(k uint64) uint32 {
	x := k
	x ^= x >> 33
	x *= 0xff51afd7ed558ccd
	x ^= x >> 33
	x *= 0xc4ceb9fe1a85ec53
	x ^= x >> 33
	return uint32(x)
}

func (c *LRUCache) Reset(maxEntries int32, maxBytes uint32) {
	if maxEntries > poolCap {
		maxEntries = poolCap
	}
	c.maxEntries = maxEntries
	c.maxBytes = maxBytes
	c.head = nullIdx
	c.tail = nullIdx
	c.count = 0
	c.usedBytes = 0
	c.hits = 0
	c.misses = 0
	c.evictions = 0
	c.byteEvicts = 0
	c.tombstones = 0
	c.freeTop = maxEntries

	for i := int32(0); i < poolCap; i++ {
		c.nodes[i].inUse = false
		c.nodes[i].prev = nullIdx
		c.nodes[i].next = nullIdx
	}
	for i := int32(0); i < maxEntries; i++ {
		c.freeStack[i] = maxEntries - 1 - i
	}
	for i := 0; i < tableCap; i++ {
		c.table[i].node = slotFree
		c.table[i].key = 0
	}
}

func (c *LRUCache) rehashTable() {
	for i := 0; i < tableCap; i++ {
		c.table[i].node = slotFree
		c.table[i].key = 0
	}
	c.tombstones = 0
	cur := c.head
	for cur != nullIdx {
		c.insertSlot(c.nodes[cur].key, cur)
		cur = c.nodes[cur].next
	}
}

func (c *LRUCache) findSlot(key uint64) int32 {
	idx := hashKey64(key) & tableMsk
	for probe := 0; probe < tableCap; probe++ {
		n := c.table[idx].node
		if n == slotFree {
			return nullIdx
		}
		if n >= 0 && c.table[idx].key == key {
			return int32(idx)
		}
		idx = (idx + 1) & tableMsk
	}
	return nullIdx
}

func (c *LRUCache) insertSlot(key uint64, nodeIdx int32) {
	if c.tombstones > tableCap/4 {
		c.rehashTable()
	}
	idx := hashKey64(key) & tableMsk
	firstTomb := int32(-1)
	for probe := 0; probe < tableCap; probe++ {
		n := c.table[idx].node
		if n == slotFree {
			target := int32(idx)
			if firstTomb >= 0 {
				target = firstTomb
				c.tombstones--
			}
			c.table[target].key = key
			c.table[target].node = nodeIdx
			return
		}
		if n == slotTomb && firstTomb < 0 {
			firstTomb = int32(idx)
		} else if n >= 0 && c.table[idx].key == key {
			c.table[idx].node = nodeIdx
			return
		}
		idx = (idx + 1) & tableMsk
	}
}

func (c *LRUCache) unlinkNode(idx int32) {
	p := c.nodes[idx].prev
	nx := c.nodes[idx].next
	if p != nullIdx {
		c.nodes[p].next = nx
	} else {
		c.head = nx
	}
	if nx != nullIdx {
		c.nodes[nx].prev = p
	} else {
		c.tail = p
	}
	c.nodes[idx].prev = nullIdx
	c.nodes[idx].next = nullIdx
}

func (c *LRUCache) pushFront(idx int32) {
	c.nodes[idx].prev = nullIdx
	c.nodes[idx].next = c.head
	if c.head != nullIdx {
		c.nodes[c.head].prev = idx
	}
	c.head = idx
	if c.tail == nullIdx {
		c.tail = idx
	}
}

func (c *LRUCache) moveToFront(idx int32) {
	if c.head == idx {
		return
	}
	c.unlinkNode(idx)
	c.pushFront(idx)
}

func (c *LRUCache) evictTail(byBudget bool) {
	if c.tail == nullIdx {
		return
	}
	idx := c.tail
	slot := c.findSlot(c.nodes[idx].key)
	if slot >= 0 {
		c.table[slot].node = slotTomb
		c.tombstones++
	}
	c.unlinkNode(idx)
	c.usedBytes -= c.nodes[idx].size
	c.count--
	c.nodes[idx].inUse = false
	c.freeStack[c.freeTop] = idx
	c.freeTop++
	c.evictions++
	if byBudget {
		c.byteEvicts++
	}
}

func (c *LRUCache) Get(key uint64) (uint64, bool) {
	slot := c.findSlot(key)
	if slot < 0 {
		c.misses++
		return 0, false
	}
	idx := c.table[slot].node
	c.hits++
	c.moveToFront(idx)
	return c.nodes[idx].val, true
}

func (c *LRUCache) Put(key uint64, val uint64, size uint32) bool {
	if size > c.maxBytes || c.maxEntries <= 0 {
		return false
	}
	slot := c.findSlot(key)
	if slot >= 0 {
		idx := c.table[slot].node
		oldSize := c.nodes[idx].size
		c.nodes[idx].val = val
		c.nodes[idx].size = size
		c.usedBytes = c.usedBytes - oldSize + size
		c.moveToFront(idx)
		for c.usedBytes > c.maxBytes && c.count > 1 {
			// Evict tail (if tail somehow became idx, shouldn't happen since idx is head and count > 1)
			c.evictTail(true)
		}
		return true
	}

	for c.count >= c.maxEntries || (c.usedBytes+size > c.maxBytes && c.count > 0) {
		byBudget := c.usedBytes+size > c.maxBytes
		c.evictTail(byBudget)
	}

	if c.freeTop <= 0 {
		return false
	}
	c.freeTop--
	idx := c.freeStack[c.freeTop]
	c.nodes[idx].key = key
	c.nodes[idx].val = val
	c.nodes[idx].size = size
	c.nodes[idx].inUse = true
	c.pushFront(idx)
	c.insertSlot(key, idx)
	c.count++
	c.usedBytes += size
	return true
}

func (c *LRUCache) Delete(key uint64) bool {
	slot := c.findSlot(key)
	if slot < 0 {
		return false
	}
	idx := c.table[slot].node
	c.table[slot].node = slotTomb
	c.tombstones++
	c.unlinkNode(idx)
	c.usedBytes -= c.nodes[idx].size
	c.count--
	c.nodes[idx].inUse = false
	c.freeStack[c.freeTop] = idx
	c.freeTop++
	return true
}

func (c *LRUCache) VerifyIntegrity() bool {
	var fwd int32
	var bytesSum uint32
	cur := c.head
	prev := int32(nullIdx)
	for cur != nullIdx {
		if c.nodes[cur].prev != prev || !c.nodes[cur].inUse {
			return false
		}
		if c.findSlot(c.nodes[cur].key) < 0 {
			return false
		}
		bytesSum += c.nodes[cur].size
		fwd++
		if fwd > c.maxEntries {
			return false
		}
		prev = cur
		cur = c.nodes[cur].next
	}
	if prev != c.tail || fwd != c.count || bytesSum != c.usedBytes {
		return false
	}
	if c.usedBytes > c.maxBytes {
		return false
	}
	return true
}

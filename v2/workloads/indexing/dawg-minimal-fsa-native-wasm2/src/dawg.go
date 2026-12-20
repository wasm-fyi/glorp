package main

const (
	MaxWordLen    = 28
	MaxStates     = 8192
	MaxEdges      = 16384
	RegBuckets    = 16384 // power of 2
	NullState     = uint32(0xFFFFFFFF)
)

type Edge struct {
	Label  uint8
	Target uint32
}

type RegState struct {
	EdgeStart uint32
	EdgeCount uint16
	IsFinal   bool
	Hash      uint32
}

// ActiveNode represents an unregistered state along the current right-spine path.
type ActiveNode struct {
	IsFinal   bool
	EdgeCount uint16
	Edges     [32]Edge // alphabet size <= 32
}

type DAWG struct {
	// Immutable registered states and packed edges
	States     [MaxStates]RegState
	StateCount uint32
	Edges      [MaxEdges]Edge
	EdgeCount  uint32

	// Open-addressed suffix equivalence registry
	Registry [RegBuckets]uint32

	// Active right-spine (unregistered states)
	Active    [MaxWordLen + 1]ActiveNode
	ActiveLen int
	PrevWord  [MaxWordLen]uint8
	PrevLen   int

	Root uint32

	// Metrics
	TrieNodesBuilt uint32
	ReusedStates   uint32
}

func (d *DAWG) Reset() {
	d.StateCount = 0
	d.EdgeCount = 0
	for i := 0; i < RegBuckets; i++ {
		d.Registry[i] = NullState
	}
	d.Active[0].IsFinal = false
	d.Active[0].EdgeCount = 0
	d.ActiveLen = 1
	d.PrevLen = 0
	d.Root = NullState
	d.TrieNodesBuilt = 1
	d.ReusedStates = 0
}

func hashActiveNode(n *ActiveNode) uint32 {
	h := uint32(2166136261)
	if n.IsFinal {
		h ^= 1
	}
	h *= 16777619
	h ^= uint32(n.EdgeCount)
	h *= 16777619
	for i := uint16(0); i < n.EdgeCount; i++ {
		h ^= uint32(n.Edges[i].Label)
		h *= 16777619
		h ^= n.Edges[i].Target
		h *= 16777619
	}
	return h
}

func (d *DAWG) equalRegAndActive(regID uint32, n *ActiveNode) bool {
	rs := &d.States[regID]
	if rs.IsFinal != n.IsFinal || rs.EdgeCount != n.EdgeCount {
		return false
	}
	base := rs.EdgeStart
	for i := uint16(0); i < n.EdgeCount; i++ {
		re := d.Edges[base+uint32(i)]
		ae := n.Edges[i]
		if re.Label != ae.Label || re.Target != ae.Target {
			return false
		}
	}
	return true
}

func (d *DAWG) registerNode(n *ActiveNode) uint32 {
	h := hashActiveNode(n)
	mask := uint32(RegBuckets - 1)
	slot := h & mask
	for {
		existing := d.Registry[slot]
		if existing == NullState {
			break
		}
		if d.States[existing].Hash == h && d.equalRegAndActive(existing, n) {
			d.ReusedStates++
			return existing
		}
		slot = (slot + 1) & mask
	}

	sid := d.StateCount
	d.StateCount++
	eStart := d.EdgeCount
	for i := uint16(0); i < n.EdgeCount; i++ {
		d.Edges[d.EdgeCount] = n.Edges[i]
		d.EdgeCount++
	}
	d.States[sid] = RegState{
		EdgeStart: eStart,
		EdgeCount: n.EdgeCount,
		IsFinal:   n.IsFinal,
		Hash:      h,
	}
	d.Registry[slot] = sid
	return sid
}

// replaceOrRegister registers active suffix states from the tip down to commonPrefixLen.
func (d *DAWG) replaceOrRegister(targetDepth int) {
	for d.ActiveLen-1 > targetDepth {
		tipIdx := d.ActiveLen - 1
		regChild := d.registerNode(&d.Active[tipIdx])
		d.ActiveLen--
		parent := &d.Active[tipIdx-1]
		// Attach registered child to parent's rightmost transition
		parent.Edges[parent.EdgeCount-1].Target = regChild
	}
}

func (d *DAWG) AddSortedWord(w []uint8) {
	lcp := 0
	limit := len(w)
	if d.PrevLen < limit {
		limit = d.PrevLen
	}
	for lcp < limit && d.PrevWord[lcp] == w[lcp] {
		lcp++
	}
	// Skip exact duplicate if any
	if lcp == len(w) && lcp == d.PrevLen {
		return
	}

	d.replaceOrRegister(lcp)

	for i := lcp; i < len(w); i++ {
		parent := &d.Active[d.ActiveLen-1]
		parent.Edges[parent.EdgeCount] = Edge{
			Label:  w[i],
			Target: NullState,
		}
		parent.EdgeCount++

		d.Active[d.ActiveLen].IsFinal = false
		d.Active[d.ActiveLen].EdgeCount = 0
		d.ActiveLen++
		d.TrieNodesBuilt++
	}
	d.Active[d.ActiveLen-1].IsFinal = true

	for i := 0; i < len(w); i++ {
		d.PrevWord[i] = w[i]
	}
	d.PrevLen = len(w)
}

func (d *DAWG) Finish() {
	d.replaceOrRegister(0)
	d.Root = d.registerNode(&d.Active[0])
	d.ActiveLen = 0
}

func (d *DAWG) findTransition(state uint32, label uint8) uint32 {
	rs := &d.States[state]
	lo := uint32(0)
	hi := uint32(rs.EdgeCount)
	base := rs.EdgeStart
	for lo < hi {
		mid := lo + ((hi - lo) >> 1)
		c := d.Edges[base+mid].Label
		if c < label {
			lo = mid + 1
		} else if c > label {
			hi = mid
		} else {
			return d.Edges[base+mid].Target
		}
	}
	return NullState
}

func (d *DAWG) Contains(w []uint8) bool {
	if d.Root == NullState {
		return false
	}
	cur := d.Root
	for i := 0; i < len(w); i++ {
		cur = d.findTransition(cur, w[i])
		if cur == NullState {
			return false
		}
	}
	return d.States[cur].IsFinal
}

func (d *DAWG) EnumerateHash() (uint32, uint64) {
	if d.Root == NullState {
		return 0, 0
	}
	type Frame struct {
		state   uint32
		edgeIdx uint16
	}
	var stack [MaxWordLen + 2]Frame
	var buf [MaxWordLen]uint8
	sp := 0
	stack[0] = Frame{state: d.Root, edgeIdx: 0}
	sp = 1

	count := uint32(0)
	h := uint64(14695981039346656037)

	for sp > 0 {
		top := &stack[sp-1]
		rs := &d.States[top.state]
		if top.edgeIdx == 0 && rs.IsFinal {
			count++
			wordLen := sp - 1
			for i := 0; i < wordLen; i++ {
				h = (h ^ uint64(buf[i])) * 1099511628211
			}
			h = (h ^ 0xFF) * 1099511628211
		}
		if top.edgeIdx < rs.EdgeCount {
			e := d.Edges[rs.EdgeStart+uint32(top.edgeIdx)]
			top.edgeIdx++
			buf[sp-1] = e.Label
			stack[sp] = Frame{state: e.Target, edgeIdx: 0}
			sp++
		} else {
			sp--
		}
	}
	return count, h
}

package main

const (
	MaxVertices = 256
	MaxEdges    = 16384
	MaxBlossoms = 2 * MaxVertices
	NoEdge      = -1
	NoVertex    = -1
)

type Edge struct {
	U int32
	V int32
	W int64 // original min-weight cost
}

type Graph struct {
	N     int
	Edges []Edge
}

// Deterministic xoshiro256++ PRNG
type Rng struct {
	s0 uint64
	s1 uint64
}

func splitmix64(x *uint64) uint64 {
	*x += 0x9e3779b97f4a7c15
	z := *x
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func newRng(seed uint64) Rng {
	x := seed
	r := Rng{
		s0: splitmix64(&x),
		s1: splitmix64(&x),
	}
	if (r.s0 | r.s1) == 0 {
		r.s0 = 1
	}
	return r
}

func (r *Rng) nextU64() uint64 {
	x := r.s0
	y := r.s1
	r.s0 = y
	x ^= x << 23
	r.s1 = x ^ y ^ (x >> 17) ^ (y >> 26)
	return r.s1 + y
}

func (r *Rng) nextRange(lo, hi int) int {
	if hi <= lo {
		return lo
	}
	span := uint64(hi - lo + 1)
	return lo + int(r.nextU64()%span)
}

// SolveResult holds optimal matching outputs and primal-dual diagnostics
type SolveResult struct {
	OK               bool
	ErrorCode        uint64
	MinWeight        int64
	DualObjective2x  int64
	BlossomsFormed   int
	BlossomsExpanded int
	DualUpdates      int
	HeapPops         int
	Digest           uint64
}

// Solver holds all pre-allocated buffers for Edmonds' weighted blossom solver,
// reused across graph instances and benchmark() calls for zero leaking growth.
type Solver struct {
	n      int
	m      int
	bigW   int64
	maxW   int64
	curDel int64 // cumulative dual delta within current stage

	// Transformed max-weight edges & adjacency
	origW    []int64
	weight   []int64
	endpoint []int
	adjHead  []int
	adjNext  []int
	adjEndp  []int

	// Matching state: mate[v] is endpoint p with endpoint[p] = mate vertex, endpoint[p^1] = v
	mate []int

	// Blossom hierarchy (indices 0..n-1 are trivial vertices, n..2n-1 are non-trivial blossoms)
	inBlossom        []int
	blossomParent    []int
	blossomBase      []int
	blossomChilds    [][]int
	blossomEndps     [][]int
	blossomBestEdges [][]int
	unusedBlossoms   []int
	dualVar          []int64

	// Alternating forest state
	label     []int // 0 = free, 1 = S, 2 = T, 5 = temp marker in scanBlossom
	labelEnd  []int
	bestEdge  []int
	queue     []int
	queueHead int

	// Scratch buffers reused per operation
	pathScratch  []int
	endpScratch  []int
	bestEdgeTmp  []int
	allowEdge    []bool
	blossomVerts []int
	verifyBloss  []int
	edgeOrder    []int

	// Three event-time slack priority queues (container/heap)
	pqFree SlackHeap // S -> free vertex events: key = curDel + slack
	pqSS   SlackHeap // S -> S blossom/augment events: key = 2*curDel + slack
	pqExp  SlackHeap // T-blossom dual==0 expansion events: key = 2*curDel + dualVar[b]

	// Stats
	blossomsFormed   int
	blossomsExpanded int
	dualUpdates      int
	heapPops         int
}

func newSolver() *Solver {
	s := &Solver{
		origW:            make([]int64, 0, MaxEdges),
		weight:           make([]int64, 0, MaxEdges),
		endpoint:         make([]int, 0, 2*MaxEdges),
		adjHead:          make([]int, MaxVertices),
		adjNext:          make([]int, 0, 2*MaxEdges),
		adjEndp:          make([]int, 0, 2*MaxEdges),
		mate:             make([]int, MaxVertices),
		inBlossom:        make([]int, MaxVertices),
		blossomParent:    make([]int, MaxBlossoms),
		blossomBase:      make([]int, MaxBlossoms),
		blossomChilds:    make([][]int, MaxBlossoms),
		blossomEndps:     make([][]int, MaxBlossoms),
		blossomBestEdges: make([][]int, MaxBlossoms),
		unusedBlossoms:   make([]int, 0, MaxVertices),
		dualVar:          make([]int64, MaxBlossoms),
		label:            make([]int, MaxBlossoms),
		labelEnd:         make([]int, MaxBlossoms),
		bestEdge:         make([]int, MaxBlossoms),
		queue:            make([]int, 0, MaxVertices),
		pathScratch:      make([]int, 0, MaxVertices),
		endpScratch:      make([]int, 0, MaxVertices),
		bestEdgeTmp:      make([]int, MaxBlossoms),
		allowEdge:        make([]bool, MaxEdges),
		blossomVerts:     make([]int, 0, MaxVertices),
		verifyBloss:      make([]int, 0, MaxVertices),
		edgeOrder:        make([]int, 0, MaxVertices),
		pqFree:           newSlackHeap(4096),
		pqSS:             newSlackHeap(4096),
		pqExp:            newSlackHeap(512),
	}
	for i := 0; i < MaxBlossoms; i++ {
		s.blossomChilds[i] = make([]int, 0, 16)
		s.blossomEndps[i] = make([]int, 0, 16)
		s.blossomBestEdges[i] = make([]int, 0, 32)
	}
	return s
}

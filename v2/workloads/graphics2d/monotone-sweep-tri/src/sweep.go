package main

import (
	"math"
	"sort"
)

type Pt struct {
	X, Y float64
}

type VType uint8

const (
	VStart VType = iota
	VEnd
	VRegularLeft  // interior is to the right (left boundary going down)
	VRegularRight // interior is to the left (right boundary going down)
	VSplit
	VMerge
)

type HalfEdge struct {
	Origin  int
	Twin    int
	Next    int
	Prev    int
	Helper  int
	BstNode int
	Angle   float64
	Visited bool
	IsBnd   bool // original polygon boundary edge (interior to left)
}

type BSTNode struct {
	Edge   int
	Left   int
	Right  int
	Parent int
	Active bool
}

type Diag struct {
	U, V int
}

type Tri struct {
	A, B, C int
}

type MonotoneWorkspace struct {
	Verts    []Pt
	RingNext []int
	RingPrev []int
	VTypes   []VType
	Order    []int

	Edges     []HalfEdge
	BST       []BSTNode
	BSTRoot   int
	Diags     []Diag
	OutAdj    [][]int
	Faces     [][]int
	Tris      []Tri
	MonotoneV []int
	MonotoneC []uint8
	Stack     []int
}

func newWorkspace() *MonotoneWorkspace {
	return &MonotoneWorkspace{
		Verts:     make([]Pt, 0, 256),
		RingNext:  make([]int, 0, 256),
		RingPrev:  make([]int, 0, 256),
		VTypes:    make([]VType, 0, 256),
		Order:     make([]int, 0, 256),
		Edges:     make([]HalfEdge, 0, 1024),
		BST:       make([]BSTNode, 0, 512),
		BSTRoot:   -1,
		Diags:     make([]Diag, 0, 256),
		OutAdj:    make([][]int, 256),
		Faces:     make([][]int, 0, 128),
		Tris:      make([]Tri, 0, 512),
		MonotoneV: make([]int, 0, 256),
		MonotoneC: make([]uint8, 0, 256),
		Stack:     make([]int, 0, 256),
	}
}

func (ws *MonotoneWorkspace) reset() {
	ws.Verts = ws.Verts[:0]
	ws.RingNext = ws.RingNext[:0]
	ws.RingPrev = ws.RingPrev[:0]
	ws.VTypes = ws.VTypes[:0]
	ws.Order = ws.Order[:0]
	ws.Edges = ws.Edges[:0]
	ws.BST = ws.BST[:0]
	ws.BSTRoot = -1
	ws.Diags = ws.Diags[:0]
	for i := range ws.OutAdj {
		ws.OutAdj[i] = ws.OutAdj[i][:0]
	}
	for i := range ws.Faces {
		ws.Faces[i] = ws.Faces[i][:0]
	}
	ws.Faces = ws.Faces[:0]
	ws.Tris = ws.Tris[:0]
}

// Strict top-to-bottom vertex ordering (higher Y first, then smaller X)
func ptAbove(a, b Pt) bool {
	if math.Abs(a.Y-b.Y) > 1e-9 {
		return a.Y > b.Y
	}
	return a.X < b.X
}

func orient(a, b, c Pt) float64 {
	return (b.X-a.X)*(c.Y-a.Y) - (b.Y-a.Y)*(c.X-a.X)
}

func (ws *MonotoneWorkspace) addRing(pts []Pt) {
	base := len(ws.Verts)
	n := len(pts)
	for i := 0; i < n; i++ {
		ws.Verts = append(ws.Verts, pts[i])
		ws.RingNext = append(ws.RingNext, base+((i+1)%n))
		ws.RingPrev = append(ws.RingPrev, base+((i+n-1)%n))
		ws.VTypes = append(ws.VTypes, VRegularLeft)
	}
}

func (ws *MonotoneWorkspace) classifyVertices() {
	n := len(ws.Verts)
	for i := 0; i < n; i++ {
		p := ws.Verts[i]
		prev := ws.Verts[ws.RingPrev[i]]
		next := ws.Verts[ws.RingNext[i]]

		prevBelow := ptAbove(p, prev)
		nextBelow := ptAbove(p, next)
		ccw := orient(prev, p, next) > 0.0

		if prevBelow && nextBelow {
			if ccw {
				ws.VTypes[i] = VStart
			} else {
				ws.VTypes[i] = VSplit
			}
		} else if !prevBelow && !nextBelow {
			if ccw {
				ws.VTypes[i] = VEnd
			} else {
				ws.VTypes[i] = VMerge
			}
		} else if !prevBelow && nextBelow {
			// Edge enters from above, leaves downward -> interior is on right (left chain)
			ws.VTypes[i] = VRegularLeft
		} else {
			ws.VTypes[i] = VRegularRight
		}
	}
}

func (ws *MonotoneWorkspace) edgeXAtY(edgeIdx int, y float64) float64 {
	e := ws.Edges[edgeIdx]
	a := ws.Verts[e.Origin]
	b := ws.Verts[ws.Edges[e.Twin].Origin]
	if math.Abs(a.Y-b.Y) < 1e-11 {
		if a.X < b.X {
			return a.X
		}
		return b.X
	}
	return a.X + (y-a.Y)*(b.X-a.X)/(b.Y-a.Y)
}

func (ws *MonotoneWorkspace) bstInsert(edgeIdx int, sweepY float64) {
	xNew := ws.edgeXAtY(edgeIdx, sweepY)
	nodeIdx := len(ws.BST)
	ws.BST = append(ws.BST, BSTNode{
		Edge:   edgeIdx,
		Left:   -1,
		Right:  -1,
		Parent: -1,
		Active: true,
	})
	ws.Edges[edgeIdx].BstNode = nodeIdx

	if ws.BSTRoot == -1 {
		ws.BSTRoot = nodeIdx
		return
	}
	cur := ws.BSTRoot
	for {
		xCur := ws.edgeXAtY(ws.BST[cur].Edge, sweepY)
		goLeft := xNew < xCur
		if math.Abs(xNew-xCur) <= 1e-9 {
			// Compare at slightly lower Y if sharing top endpoint
			xNewLo := ws.edgeXAtY(edgeIdx, sweepY-0.01)
			xCurLo := ws.edgeXAtY(ws.BST[cur].Edge, sweepY-0.01)
			goLeft = xNewLo < xCurLo
		}
		if goLeft {
			if ws.BST[cur].Left == -1 {
				ws.BST[cur].Left = nodeIdx
				ws.BST[nodeIdx].Parent = cur
				return
			}
			cur = ws.BST[cur].Left
		} else {
			if ws.BST[cur].Right == -1 {
				ws.BST[cur].Right = nodeIdx
				ws.BST[nodeIdx].Parent = cur
				return
			}
			cur = ws.BST[cur].Right
		}
	}
}

func (ws *MonotoneWorkspace) bstTransplant(u, v int) {
	p := ws.BST[u].Parent
	if p == -1 {
		ws.BSTRoot = v
	} else if u == ws.BST[p].Left {
		ws.BST[p].Left = v
	} else {
		ws.BST[p].Right = v
	}
	if v != -1 {
		ws.BST[v].Parent = p
	}
}

func (ws *MonotoneWorkspace) bstDelete(edgeIdx int) {
	z := ws.Edges[edgeIdx].BstNode
	if z < 0 || !ws.BST[z].Active {
		return
	}
	ws.BST[z].Active = false
	ws.Edges[edgeIdx].BstNode = -1

	if ws.BST[z].Left == -1 {
		ws.bstTransplant(z, ws.BST[z].Right)
	} else if ws.BST[z].Right == -1 {
		ws.bstTransplant(z, ws.BST[z].Left)
	} else {
		y := ws.BST[z].Right
		for ws.BST[y].Left != -1 {
			y = ws.BST[y].Left
		}
		if ws.BST[y].Parent != z {
			ws.bstTransplant(y, ws.BST[y].Right)
			ws.BST[y].Right = ws.BST[z].Right
			ws.BST[ws.BST[y].Right].Parent = y
		}
		ws.bstTransplant(z, y)
		ws.BST[y].Left = ws.BST[z].Left
		ws.BST[ws.BST[y].Left].Parent = y
	}
}

// Find edge in BST directly to the left of point p
func (ws *MonotoneWorkspace) bstFindLeft(p Pt) int {
	cur := ws.BSTRoot
	bestEdge := -1
	bestX := -1e30
	for cur != -1 {
		e := ws.BST[cur].Edge
		x := ws.edgeXAtY(e, p.Y)
		if x < p.X-1e-9 {
			if x > bestX {
				bestX = x
				bestEdge = e
			}
			cur = ws.BST[cur].Right
		} else {
			cur = ws.BST[cur].Left
		}
	}
	return bestEdge
}

func (ws *MonotoneWorkspace) addHalfEdgePair(u, v int, isBnd bool) int {
	e0 := len(ws.Edges)
	e1 := e0 + 1
	du := ws.Verts[v]
	pu := ws.Verts[u]
	ang0 := math.Atan2(du.Y-pu.Y, du.X-pu.X)
	ang1 := math.Atan2(pu.Y-du.Y, pu.X-du.X)

	ws.Edges = append(ws.Edges,
		HalfEdge{Origin: u, Twin: e1, Next: -1, Prev: -1, Helper: -1, BstNode: -1, Angle: ang0, IsBnd: isBnd},
		HalfEdge{Origin: v, Twin: e0, Next: -1, Prev: -1, Helper: -1, BstNode: -1, Angle: ang1, IsBnd: false},
	)
	return e0
}

func (ws *MonotoneWorkspace) addDiag(u, v int) {
	if u == v || ws.RingNext[u] == v || ws.RingPrev[u] == v {
		return
	}
	for _, d := range ws.Diags {
		if (d.U == u && d.V == v) || (d.U == v && d.V == u) {
			return
		}
	}
	ws.Diags = append(ws.Diags, Diag{u, v})
}

func (ws *MonotoneWorkspace) buildMonotoneFaces() {
	n := len(ws.Verts)
	// Map vertex v -> boundary half-edge starting at v (edge i goes v -> RingNext[v])
	bndEdge := make([]int, n)
	for v := 0; v < n; v++ {
		bndEdge[v] = ws.addHalfEdgePair(v, ws.RingNext[v], true)
	}

	ws.classifyVertices()

	ws.Order = ws.Order[:0]
	for i := 0; i < n; i++ {
		ws.Order = append(ws.Order, i)
	}
	sort.Slice(ws.Order, func(a, b int) bool {
		return ptAbove(ws.Verts[ws.Order[a]], ws.Verts[ws.Order[b]])
	})

	// Sweep top-to-bottom inserting diagonals to eliminate Split/Merge vertices
	for _, vi := range ws.Order {
		p := ws.Verts[vi]
		eCur := bndEdge[vi]
		ePrev := bndEdge[ws.RingPrev[vi]]

		switch ws.VTypes[vi] {
		case VStart:
			ws.bstInsert(eCur, p.Y)
			ws.Edges[eCur].Helper = vi

		case VEnd:
			h := ws.Edges[ePrev].Helper
			if h >= 0 && ws.VTypes[h] == VMerge {
				ws.addDiag(vi, h)
			}
			ws.bstDelete(ePrev)

		case VSplit:
			ej := ws.bstFindLeft(p)
			if ej >= 0 {
				h := ws.Edges[ej].Helper
				if h >= 0 {
					ws.addDiag(vi, h)
				}
				ws.Edges[ej].Helper = vi
			}
			ws.bstInsert(eCur, p.Y)
			ws.Edges[eCur].Helper = vi

		case VMerge:
			h := ws.Edges[ePrev].Helper
			if h >= 0 && ws.VTypes[h] == VMerge {
				ws.addDiag(vi, h)
			}
			ws.bstDelete(ePrev)
			ej := ws.bstFindLeft(p)
			if ej >= 0 {
				hj := ws.Edges[ej].Helper
				if hj >= 0 && ws.VTypes[hj] == VMerge {
					ws.addDiag(vi, hj)
				}
				ws.Edges[ej].Helper = vi
			}

		case VRegularLeft:
			h := ws.Edges[ePrev].Helper
			if h >= 0 && ws.VTypes[h] == VMerge {
				ws.addDiag(vi, h)
			}
			ws.bstDelete(ePrev)
			ws.bstInsert(eCur, p.Y)
			ws.Edges[eCur].Helper = vi

		case VRegularRight:
			ej := ws.bstFindLeft(p)
			if ej >= 0 {
				hj := ws.Edges[ej].Helper
				if hj >= 0 && ws.VTypes[hj] == VMerge {
					ws.addDiag(vi, hj)
				}
				ws.Edges[ej].Helper = vi
			}
		}
	}

	// Add diagonal half-edges (both twin sides are interior!)
	for _, d := range ws.Diags {
		e0 := ws.addHalfEdgePair(d.U, d.V, false)
		ws.Edges[e0].IsBnd = true
		ws.Edges[e0^1].IsBnd = true
	}

	// Link half-edge Next/Prev around each vertex by sorting outgoing edges CCW
	for v := 0; v < n; v++ {
		ws.OutAdj[v] = ws.OutAdj[v][:0]
	}
	for ei := 0; ei < len(ws.Edges); ei++ {
		u := ws.Edges[ei].Origin
		ws.OutAdj[u] = append(ws.OutAdj[u], ei)
	}

	// Link DCEL Next pointers: when arriving at v along twin(out_k) (i.e. e_in whose Twin is out_k),
	// the interior face to the left continues along the next edge clockwise around v!
	for v := 0; v < n; v++ {
		adj := ws.OutAdj[v]
		if len(adj) == 0 {
			continue
		}
		sort.Slice(adj, func(i, j int) bool {
			return ws.Edges[adj[i]].Angle < ws.Edges[adj[j]].Angle
		})
		m := len(adj)
		for k := 0; k < m; k++ {
			outK := adj[k]
			inEdge := ws.Edges[outK].Twin
			if !ws.Edges[inEdge].IsBnd {
				continue
			}
			// Next edge clockwise from outK in CCW-sorted list is (k + m - 1) % m
			nextOut := adj[(k+m-1)%m]
			ws.Edges[inEdge].Next = nextOut
			ws.Edges[nextOut].Prev = inEdge
		}
	}

	// Extract all interior CCW faces
	for ei := 0; ei < len(ws.Edges); ei++ {
		if !ws.Edges[ei].IsBnd || ws.Edges[ei].Visited || ws.Edges[ei].Next < 0 {
			continue
		}
		face := make([]int, 0, 16)
		cur := ei
		area2 := 0.0
		for cur >= 0 && !ws.Edges[cur].Visited {
			ws.Edges[cur].Visited = true
			u := ws.Edges[cur].Origin
			v := ws.Edges[ws.Edges[cur].Twin].Origin
			face = append(face, u)
			area2 += ws.Verts[u].X*ws.Verts[v].Y - ws.Verts[v].X*ws.Verts[u].Y
			cur = ws.Edges[cur].Next
			if cur == ei {
				break
			}
		}
		// Keep positive-area (CCW interior) faces with >= 3 vertices
		if len(face) >= 3 && area2 > 1e-6 {
			ws.Faces = append(ws.Faces, face)
		}
	}
}

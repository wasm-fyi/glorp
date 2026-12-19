package main

import "sort"

const (
	MaxDNodes   = 32768
	MaxPathHeap = 16384
)

// DNode represents a node in Eppstein's persistent 3-heap sidetrack DAG D(G).
// Left/Right are persistent leftist-heap tree children (preserving H_T min-heap property).
// Ext points to the binary min-heap root of remaining sidetrack edges leaving the same vertex u.
type DNode struct {
	Delta int64
	Edge  int32
	To    int32
	Left  int32
	Right int32
	Ext   int32
	Npl   int32
}

type PathCand struct {
	Cost int64
	Node int32
}

type PathMinHeap struct {
	Buf [MaxPathHeap]PathCand
	Len int32
}

func (h *PathMinHeap) Reset() {
	h.Len = 0
}

func (h *PathMinHeap) Push(c PathCand) {
	if h.Len >= MaxPathHeap {
		return
	}
	i := h.Len
	h.Len++
	h.Buf[i] = c
	for i > 0 {
		p := (i - 1) >> 1
		if h.Buf[i].Cost < h.Buf[p].Cost || (h.Buf[i].Cost == h.Buf[p].Cost && h.Buf[i].Node < h.Buf[p].Node) {
			h.Buf[i], h.Buf[p] = h.Buf[p], h.Buf[i]
			i = p
		} else {
			break
		}
	}
}

func (h *PathMinHeap) Pop() PathCand {
	top := h.Buf[0]
	h.Len--
	if h.Len > 0 {
		h.Buf[0] = h.Buf[h.Len]
		i := int32(0)
		for {
			l := (i << 1) + 1
			if l >= h.Len {
				break
			}
			best := l
			r := l + 1
			if r < h.Len && (h.Buf[r].Cost < h.Buf[l].Cost || (h.Buf[r].Cost == h.Buf[l].Cost && h.Buf[r].Node < h.Buf[l].Node)) {
				best = r
			}
			if h.Buf[best].Cost < h.Buf[i].Cost || (h.Buf[best].Cost == h.Buf[i].Cost && h.Buf[best].Node < h.Buf[i].Node) {
				h.Buf[i], h.Buf[best] = h.Buf[best], h.Buf[i]
				i = best
			} else {
				break
			}
		}
	}
	return top
}

type Sidetrack struct {
	Delta int64
	Edge  int32
	To    int32
}

type SidetrackView struct {
	Data *[MaxEdges]Sidetrack
	N    int
}

func (s *SidetrackView) Len() int { return s.N }
func (s *SidetrackView) Less(i, j int) bool {
	if s.Data[i].Delta != s.Data[j].Delta {
		return s.Data[i].Delta < s.Data[j].Delta
	}
	return s.Data[i].Edge < s.Data[j].Edge
}
func (s *SidetrackView) Swap(i, j int) { s.Data[i], s.Data[j] = s.Data[j], s.Data[i] }

type EppsteinWorkspace struct {
	Spt       ReverseSPT
	DNodes    [MaxDNodes]DNode
	DCount    int32
	HT        [MaxNodes]int32
	HOutRoot  [MaxNodes]int32
	SideTmp   [MaxEdges]Sidetrack
	SideView  SidetrackView
	BinIdx    [MaxEdges]int32
	PathHeap  PathMinHeap
	BruteHeap DijkMinHeap
}

func (ws *EppsteinWorkspace) allocNode(delta int64, edge, to, ext int32) int32 {
	if ws.DCount >= MaxDNodes {
		return -1
	}
	id := ws.DCount
	ws.DCount++
	ws.DNodes[id] = DNode{
		Delta: delta,
		Edge:  edge,
		To:    to,
		Left:  -1,
		Right: -1,
		Ext:   ext,
		Npl:   1,
	}
	return id
}

func (ws *EppsteinWorkspace) nodeNpl(id int32) int32 {
	if id < 0 {
		return 0
	}
	return ws.DNodes[id].Npl
}

func (ws *EppsteinWorkspace) mergePersistent(a, b int32) int32 {
	if a < 0 {
		return b
	}
	if b < 0 {
		return a
	}
	if ws.DNodes[b].Delta < ws.DNodes[a].Delta {
		a, b = b, a
	}
	if ws.DCount >= MaxDNodes {
		return a
	}
	copyID := ws.DCount
	ws.DCount++
	ws.DNodes[copyID] = ws.DNodes[a]
	mergedRight := ws.mergePersistent(ws.DNodes[copyID].Right, b)
	ws.DNodes[copyID].Right = mergedRight
	if ws.nodeNpl(ws.DNodes[copyID].Left) < ws.nodeNpl(ws.DNodes[copyID].Right) {
		ws.DNodes[copyID].Left, ws.DNodes[copyID].Right = ws.DNodes[copyID].Right, ws.DNodes[copyID].Left
	}
	ws.DNodes[copyID].Npl = ws.nodeNpl(ws.DNodes[copyID].Right) + 1
	return copyID
}

func FindKShortestWalks(g *Graph, s, t int32, k int, out []int64, ws *EppsteinWorkspace) int {
	ComputeReverseSPT(g, t, &ws.Spt)
	if !ws.Spt.Reachable[s] || k <= 0 {
		return 0
	}

	ws.DCount = 0
	for i := int32(0); i < g.N; i++ {
		ws.HT[i] = -1
		ws.HOutRoot[i] = -1
	}

	for u := int32(0); u < g.N; u++ {
		if !ws.Spt.Reachable[u] {
			continue
		}
		sc := 0
		treeE := ws.Spt.TreeEdge[u]
		for idx := g.FwdRow[u]; idx < g.FwdRow[u+1]; idx++ {
			eIdx := g.FwdIdx[idx]
			if eIdx == treeE {
				continue
			}
			e := g.Edges[eIdx]
			if !ws.Spt.Reachable[e.V] {
				continue
			}
			delta := e.W + ws.Spt.Dist[e.V] - ws.Spt.Dist[u]
			ws.SideTmp[sc] = Sidetrack{Delta: delta, Edge: eIdx, To: e.V}
			sc++
		}
		if sc == 0 {
			continue
		}
		ws.SideView.Data = &ws.SideTmp
		ws.SideView.N = sc
		sort.Sort(&ws.SideView)

		restRoot := int32(-1)
		if sc > 1 {
			m := sc - 1
			for i := 0; i < m; i++ {
				st := ws.SideTmp[i+1]
				ws.BinIdx[i] = ws.allocNode(st.Delta, st.Edge, st.To, -1)
			}
			for i := 0; i < m; i++ {
				id := ws.BinIdx[i]
				l := 2*i + 1
				r := 2*i + 2
				if l < m {
					ws.DNodes[id].Left = ws.BinIdx[l]
				}
				if r < m {
					ws.DNodes[id].Right = ws.BinIdx[r]
				}
			}
			restRoot = ws.BinIdx[0]
		}
		minSt := ws.SideTmp[0]
		ws.HOutRoot[u] = ws.allocNode(minSt.Delta, minSt.Edge, minSt.To, restRoot)
	}

	for oi := int32(0); oi < ws.Spt.OrderLen; oi++ {
		u := ws.Spt.Order[oi]
		p := ws.Spt.Parent[u]
		parentHeap := int32(-1)
		if p >= 0 {
			parentHeap = ws.HT[p]
		}
		if ws.HOutRoot[u] >= 0 {
			ws.HT[u] = ws.mergePersistent(parentHeap, ws.HOutRoot[u])
		} else {
			ws.HT[u] = parentHeap
		}
	}

	out[0] = ws.Spt.Dist[s]
	count := 1
	if k == 1 || ws.HT[s] < 0 {
		return count
	}

	ws.PathHeap.Reset()
	root := ws.HT[s]
	ws.PathHeap.Push(PathCand{
		Cost: ws.Spt.Dist[s] + ws.DNodes[root].Delta,
		Node: root,
	})

	for count < k && ws.PathHeap.Len > 0 {
		cur := ws.PathHeap.Pop()
		out[count] = cur.Cost
		count++

		dn := ws.DNodes[cur.Node]
		if dn.Left >= 0 {
			c := dn.Left
			ws.PathHeap.Push(PathCand{
				Cost: cur.Cost + (ws.DNodes[c].Delta - dn.Delta),
				Node: c,
			})
		}
		if dn.Right >= 0 {
			c := dn.Right
			ws.PathHeap.Push(PathCand{
				Cost: cur.Cost + (ws.DNodes[c].Delta - dn.Delta),
				Node: c,
			})
		}
		if dn.Ext >= 0 {
			c := dn.Ext
			ws.PathHeap.Push(PathCand{
				Cost: cur.Cost + (ws.DNodes[c].Delta - dn.Delta),
				Node: c,
			})
		}
		cross := ws.HT[dn.To]
		if cross >= 0 {
			ws.PathHeap.Push(PathCand{
				Cost: cur.Cost + ws.DNodes[cross].Delta,
				Node: cross,
			})
		}
	}
	return count
}

func BruteForceKShortestWalks(g *Graph, s, t int32, k int, out []int64, ws *EppsteinWorkspace) int {
	ws.BruteHeap.Reset()
	ws.BruteHeap.Push(DijkItem{Dist: 0, Node: s})
	count := 0
	for count < k && ws.BruteHeap.Len > 0 {
		cur := ws.BruteHeap.Pop()
		if cur.Node == t {
			out[count] = cur.Dist
			count++
		}
		for idx := g.FwdRow[cur.Node]; idx < g.FwdRow[cur.Node+1]; idx++ {
			e := g.Edges[g.FwdIdx[idx]]
			ws.BruteHeap.Push(DijkItem{Dist: cur.Dist + e.W, Node: e.V})
		}
	}
	return count
}

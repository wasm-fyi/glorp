package main

import (
	"container/heap"
	"math"
	"sort"
)

const (
	maxNodes = 512
	maxEdges = 4096
)

type Edge struct {
	From int32
	To   int32
	Lag  float64
	Next int32
}

type Task struct {
	Opt      float64
	Likely   float64
	Pess     float64
	Dur      float64
	Var      float64
	Priority uint32
}

type minNodeHeap []int32

func (h minNodeHeap) Len() int           { return len(h) }
func (h minNodeHeap) Less(i, j int) bool { return h[i] < h[j] }
func (h minNodeHeap) Swap(i, j int)      { h[i], h[j] = h[j], h[i] }
func (h *minNodeHeap) Push(x any)        { *h = append(*h, x.(int32)) }
func (h *minNodeHeap) Pop() any {
	old := *h
	n := len(old)
	x := old[n-1]
	*h = old[:n-1]
	return x
}

type Bottleneck struct {
	Node       int32
	TotalSlack float64
	FreeSlack  float64
}

type PertSolver struct {
	N          int
	M          int
	Tasks      [maxNodes]Task
	Head       [maxNodes]int32
	InDeg      [maxNodes]int32
	OutDeg     [maxNodes]int32
	Edges      [maxEdges]Edge
	Topo       [maxNodes]int32
	EST        [maxNodes]float64
	EFT        [maxNodes]float64
	LST        [maxNodes]float64
	LFT        [maxNodes]float64
	TotalSlack [maxNodes]float64
	FreeSlack  [maxNodes]float64
	EdgeSlack  [maxEdges]float64
	CritFlag   [maxNodes]uint8
	HeapBuf    minNodeHeap
	Ranks      [maxNodes]Bottleneck
}

func (s *PertSolver) Reset(n int) {
	s.N = n
	s.M = 0
	for i := 0; i < n; i++ {
		s.Head[i] = -1
		s.InDeg[i] = 0
		s.OutDeg[i] = 0
		s.EST[i] = 0
		s.EFT[i] = 0
		s.LST[i] = 0
		s.LFT[i] = 0
		s.TotalSlack[i] = 0
		s.FreeSlack[i] = 0
		s.CritFlag[i] = 0
	}
	s.HeapBuf = s.HeapBuf[:0]
}

func (s *PertSolver) AddEdge(u, v int32, lag float64) {
	if s.M >= maxEdges {
		return
	}
	e := int32(s.M)
	s.Edges[e] = Edge{From: u, To: v, Lag: lag, Next: s.Head[u]}
	s.Head[u] = e
	s.InDeg[v]++
	s.OutDeg[u]++
	s.M++
}

func (s *PertSolver) Solve() uint64 {
	n := s.N
	for i := 0; i < n; i++ {
		t := &s.Tasks[i]
		t.Dur = (t.Opt + 4.0*t.Likely + t.Pess) / 6.0
		diff := (t.Pess - t.Opt) / 6.0
		t.Var = diff * diff
	}

	var remIn [maxNodes]int32
	s.HeapBuf = s.HeapBuf[:0]
	for i := 0; i < n; i++ {
		remIn[i] = s.InDeg[i]
		if remIn[i] == 0 {
			heap.Push(&s.HeapBuf, int32(i))
		}
	}

	topoLen := 0
	for len(s.HeapBuf) > 0 {
		u := heap.Pop(&s.HeapBuf).(int32)
		s.Topo[topoLen] = u
		topoLen++
		for e := s.Head[u]; e != -1; e = s.Edges[e].Next {
			v := s.Edges[e].To
			remIn[v]--
			if remIn[v] == 0 {
				heap.Push(&s.HeapBuf, v)
			}
		}
	}

	makespan := 0.0
	for idx := 0; idx < topoLen; idx++ {
		u := s.Topo[idx]
		est := s.EST[u]
		eft := est + s.Tasks[u].Dur
		s.EFT[u] = eft
		if eft > makespan {
			makespan = eft
		}
		for e := s.Head[u]; e != -1; e = s.Edges[e].Next {
			v := s.Edges[e].To
			cand := eft + s.Edges[e].Lag
			if cand > s.EST[v] {
				s.EST[v] = cand
			}
		}
	}

	for i := 0; i < n; i++ {
		s.LFT[i] = makespan
		s.LST[i] = makespan - s.Tasks[i].Dur
	}

	for idx := topoLen - 1; idx >= 0; idx-- {
		u := s.Topo[idx]
		lft := makespan
		for e := s.Head[u]; e != -1; e = s.Edges[e].Next {
			v := s.Edges[e].To
			cand := s.LST[v] - s.Edges[e].Lag
			if cand < lft {
				lft = cand
			}
		}
		s.LFT[u] = lft
		s.LST[u] = lft - s.Tasks[u].Dur
	}

	critCount := uint64(0)
	critVar := 0.0
	slackSum := 0.0
	freeSlackSum := 0.0

	for i := 0; i < n; i++ {
		ts := s.LST[i] - s.EST[i]
		if ts < 0.0 && ts > -1e-9 {
			ts = 0.0
		}
		s.TotalSlack[i] = ts
		slackSum += ts

		fs := makespan - s.EFT[i]
		hasOut := false
		for e := s.Head[i]; e != -1; e = s.Edges[e].Next {
			v := s.Edges[e].To
			es := s.EST[v] - (s.EFT[i] + s.Edges[e].Lag)
			if es < 0.0 && es > -1e-9 {
				es = 0.0
			}
			s.EdgeSlack[e] = es
			if !hasOut || es < fs {
				fs = es
				hasOut = true
			}
		}
		s.FreeSlack[i] = fs
		freeSlackSum += fs

		if ts <= 1e-7 {
			s.CritFlag[i] = 1
			critCount++
			critVar += s.Tasks[i].Var
		}
		s.Ranks[i] = Bottleneck{
			Node:       int32(i),
			TotalSlack: ts,
			FreeSlack:  fs,
		}
	}

	rankSlice := s.Ranks[:n]
	sort.Slice(rankSlice, func(i, j int) bool {
		if math.Abs(rankSlice[i].TotalSlack-rankSlice[j].TotalSlack) > 1e-9 {
			return rankSlice[i].TotalSlack < rankSlice[j].TotalSlack
		}
		if math.Abs(rankSlice[i].FreeSlack-rankSlice[j].FreeSlack) > 1e-9 {
			return rankSlice[i].FreeSlack < rankSlice[j].FreeSlack
		}
		return rankSlice[i].Node < rankSlice[j].Node
	})

	var h uint64 = 14695981039346656037
	mix := func(v uint64) {
		h ^= v
		h *= 1099511628211
	}

	mix(uint64(topoLen))
	mix(critCount)
	// Quantize float sums to 1e-6 ticks for strict cross-engine determinism
	mix(uint64(math.Round(makespan * 1e6)))
	mix(uint64(math.Round(critVar * 1e6)))
	mix(uint64(math.Round(slackSum * 1e6)))
	mix(uint64(math.Round(freeSlackSum * 1e6)))

	topK := 16
	if n < topK {
		topK = n
	}
	for i := 0; i < topK; i++ {
		mix(uint64(rankSlice[i].Node))
		mix(uint64(math.Round(rankSlice[i].TotalSlack * 1e6)))
	}
	for e := 0; e < s.M; e++ {
		if s.EdgeSlack[e] <= 1e-7 {
			mix(uint64(s.Edges[e].From)<<16 | uint64(s.Edges[e].To))
		}
	}
	return h
}

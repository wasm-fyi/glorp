package main

import "container/heap"

// SlackEvent represents a scheduled primal-dual tightness or blossom-expansion event.
type SlackEvent struct {
	Key   int64 // event time: curDel + slack (free), 2*curDel + slack (S-S), or 2*curDel + dualVar[b] (expand)
	Id    int32 // edge index (for pqFree/pqSS) or blossom id (for pqExp)
	Aux   int32 // auxiliary target blossom/vertex id
}

// SlackHeap implements container/heap.Interface as a min-heap ordered by (Key, Id, Aux).
type SlackHeap struct {
	items []SlackEvent
	// Reusable push slot so pushing into container/heap avoids per-event heap boxing
	pending SlackEvent
}

func newSlackHeap(capHint int) SlackHeap {
	return SlackHeap{
		items: make([]SlackEvent, 0, capHint),
	}
}

func (h *SlackHeap) Reset() {
	h.items = h.items[:0]
}

func (h *SlackHeap) Len() int { return len(h.items) }

func (h *SlackHeap) Less(i, j int) bool {
	if h.items[i].Key != h.items[j].Key {
		return h.items[i].Key < h.items[j].Key
	}
	if h.items[i].Id != h.items[j].Id {
		return h.items[i].Id < h.items[j].Id
	}
	return h.items[i].Aux < h.items[j].Aux
}

func (h *SlackHeap) Swap(i, j int) {
	h.items[i], h.items[j] = h.items[j], h.items[i]
}

func (h *SlackHeap) Push(_ any) {
	h.items = append(h.items, h.pending)
}

func (h *SlackHeap) Pop() any {
	n := len(h.items)
	h.pending = h.items[n-1]
	h.items = h.items[:n-1]
	return nil
}

// PushEvent inserts a SlackEvent using stdlib container/heap with zero interface boxing allocations.
func (h *SlackHeap) PushEvent(key int64, id, aux int32) {
	h.pending = SlackEvent{Key: key, Id: id, Aux: aux}
	heap.Push(h, nil)
}

// PopEvent extracts the minimum SlackEvent via stdlib container/heap.
func (h *SlackHeap) PopEvent() SlackEvent {
	heap.Pop(h)
	return h.pending
}

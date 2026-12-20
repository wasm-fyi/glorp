package main

import "strings"

const (
	MaxTrieNodes   = 512
	MaxTrieEdges   = 1024
	MaxTrieSubs    = 1024
	MaxShareGroups = 16
	MaxShareCands  = 16
)

type ShareGroupState struct {
	Name      string
	RR        uint32
	Cands     [MaxShareCands]RouteMatch
	CandCount int
}

type SubBinding struct {
	ClientIdx   uint16
	MaxQoS      byte
	NoLocal     bool
	RetainAsPub bool
	SubID       uint32
	ShareGroup  string
	Active      bool
}

type TrieEdge struct {
	Segment string
	Child   int32
	Next    int32 // linked list of sibling exact edges
}

type TrieSubEntry struct {
	Sub  SubBinding
	Next int32
}

type TrieNode struct {
	ExactHead int32
	PlusChild int32
	HashSub   int32 // linked list head of '#' subscriptions terminating here
	SubHead   int32 // linked list head of exact/plus subscriptions terminating here
}

type RouteMatch struct {
	ClientIdx   uint16
	MaxQoS      byte
	NoLocal     bool
	RetainAsPub bool
	SubID       uint32
}

type TopicTrie struct {
	nodes       [MaxTrieNodes]TrieNode
	nodeCount   int32
	edges       [MaxTrieEdges]TrieEdge
	edgeCount   int32
	subs        [MaxTrieSubs]TrieSubEntry
	subCount    int32
	shares      [MaxShareGroups]ShareGroupState
	shareCount  int
}

func containsWildcard(s string) bool {
	for i := 0; i < len(s); i++ {
		if s[i] == '+' || s[i] == '#' {
			return true
		}
	}
	return false
}

func (t *TopicTrie) Reset() {
	t.nodeCount = 1
	t.edgeCount = 0
	t.subCount = 0
	t.nodes[0].ExactHead = -1
	t.nodes[0].PlusChild = -1
	t.nodes[0].HashSub = -1
	t.nodes[0].SubHead = -1
	for i := 0; i < t.shareCount; i++ {
		t.shares[i].Name = ""
		t.shares[i].RR = 0
		t.shares[i].CandCount = 0
	}
	t.shareCount = 0
}

func (t *TopicTrie) allocNode() int32 {
	if t.nodeCount >= MaxTrieNodes {
		return -1
	}
	id := t.nodeCount
	t.nodeCount++
	t.nodes[id].ExactHead = -1
	t.nodes[id].PlusChild = -1
	t.nodes[id].HashSub = -1
	t.nodes[id].SubHead = -1
	return id
}

// ParseTopicFilter validates MQTT 5.0 §4.7 topic filters and unwraps $share/<group>/<filter>.
func ParseTopicFilter(raw string) (filter string, shareGroup string, ok bool) {
	if len(raw) == 0 || !ValidMQTTUTF8Str(raw) {
		return "", "", false
	}
	if strings.HasPrefix(raw, "$share/") {
		rest := raw[7:]
		slash := strings.IndexByte(rest, '/')
		if slash <= 0 || slash+1 >= len(rest) {
			return "", "", false
		}
		grp := rest[:slash]
		if containsWildcard(grp) {
			return "", "", false
		}
		shareGroup = grp
		filter = rest[slash+1:]
	} else {
		filter = raw
	}

	// Validate '+' and '#' rules
	start := 0
	for {
		idx := strings.IndexByte(filter[start:], '/')
		var seg string
		last := false
		if idx < 0 {
			seg = filter[start:]
			last = true
		} else {
			seg = filter[start : start+idx]
		}
		if seg == "#" {
			if !last {
				return "", "", false
			}
		} else if seg != "+" {
			if containsWildcard(seg) {
				return "", "", false
			}
		}
		if last {
			break
		}
		start += idx + 1
	}
	return filter, shareGroup, true
}

// ValidPublishTopic validates MQTT 5.0 §4.7.1 publish topic names (no wildcards, non-empty).
func ValidPublishTopic(topic string) bool {
	if len(topic) == 0 || !ValidMQTTUTF8Str(topic) {
		return false
	}
	return !containsWildcard(topic)
}

func (t *TopicTrie) Subscribe(rawFilter string, sub SubBinding) bool {
	filter, shareGroup, ok := ParseTopicFilter(rawFilter)
	if !ok || t.subCount >= MaxTrieSubs {
		return false
	}
	sub.ShareGroup = shareGroup
	sub.Active = true

	cur := int32(0)
	start := 0
	isHash := false

	for {
		idx := strings.IndexByte(filter[start:], '/')
		var seg string
		last := false
		if idx < 0 {
			seg = filter[start:]
			last = true
		} else {
			seg = filter[start : start+idx]
		}

		if seg == "#" {
			isHash = true
			break
		} else if seg == "+" {
			nxt := t.nodes[cur].PlusChild
			if nxt < 0 {
				nxt = t.allocNode()
				if nxt < 0 {
					return false
				}
				t.nodes[cur].PlusChild = nxt
			}
			cur = nxt
		} else {
			found := int32(-1)
			e := t.nodes[cur].ExactHead
			for e >= 0 {
				if t.edges[e].Segment == seg {
					found = t.edges[e].Child
					break
				}
				e = t.edges[e].Next
			}
			if found < 0 {
				if t.edgeCount >= MaxTrieEdges {
					return false
				}
				found = t.allocNode()
				if found < 0 {
					return false
				}
				eid := t.edgeCount
				t.edgeCount++
				t.edges[eid] = TrieEdge{
					Segment: seg,
					Child:   found,
					Next:    t.nodes[cur].ExactHead,
				}
				t.nodes[cur].ExactHead = eid
			}
			cur = found
		}

		if last {
			break
		}
		start += idx + 1
	}

	// Update existing subscription if same client & shareGroup at same node
	headPtr := &t.nodes[cur].SubHead
	if isHash {
		headPtr = &t.nodes[cur].HashSub
	}
	s := *headPtr
	for s >= 0 {
		if t.subs[s].Sub.Active && t.subs[s].Sub.ClientIdx == sub.ClientIdx && t.subs[s].Sub.ShareGroup == sub.ShareGroup {
			t.subs[s].Sub = sub
			return true
		}
		s = t.subs[s].Next
	}

	sid := t.subCount
	t.subCount++
	t.subs[sid] = TrieSubEntry{Sub: sub, Next: *headPtr}
	*headPtr = sid
	return true
}

func (t *TopicTrie) Unsubscribe(rawFilter string, clientIdx uint16) bool {
	filter, shareGroup, ok := ParseTopicFilter(rawFilter)
	if !ok {
		return false
	}
	cur := int32(0)
	start := 0
	isHash := false

	for {
		idx := strings.IndexByte(filter[start:], '/')
		var seg string
		last := false
		if idx < 0 {
			seg = filter[start:]
			last = true
		} else {
			seg = filter[start : start+idx]
		}
		if seg == "#" {
			isHash = true
			break
		} else if seg == "+" {
			cur = t.nodes[cur].PlusChild
			if cur < 0 {
				return false
			}
		} else {
			found := int32(-1)
			e := t.nodes[cur].ExactHead
			for e >= 0 {
				if t.edges[e].Segment == seg {
					found = t.edges[e].Child
					break
				}
				e = t.edges[e].Next
			}
			if found < 0 {
				return false
			}
			cur = found
		}
		if last {
			break
		}
		start += idx + 1
	}

	head := t.nodes[cur].SubHead
	if isHash {
		head = t.nodes[cur].HashSub
	}
	removed := false
	for s := head; s >= 0; s = t.subs[s].Next {
		if t.subs[s].Sub.Active && t.subs[s].Sub.ClientIdx == clientIdx && t.subs[s].Sub.ShareGroup == shareGroup {
			t.subs[s].Sub.Active = false
			removed = true
		}
	}
	return removed
}

func (t *TopicTrie) matchRecursive(node int32, topic string, off int, depth int, isDollar bool, dst []RouteMatch) []RouteMatch {
	if node < 0 {
		return dst
	}

	// '#' wildcard at current node matches remaining levels (except root wildcard against '$'-prefixed topic §4.7.2)
	if !(depth == 0 && isDollar) {
		for s := t.nodes[node].HashSub; s >= 0; s = t.subs[s].Next {
			if t.subs[s].Sub.Active {
				dst = t.recordCandidate(dst, t.subs[s].Sub)
			}
		}
	}

	if off > len(topic) {
		return dst
	}

	slash := strings.IndexByte(topic[off:], '/')
	var seg string
	last := false
	var nextOff int
	if slash < 0 {
		seg = topic[off:]
		last = true
		nextOff = len(topic)
	} else {
		seg = topic[off : off+slash]
		nextOff = off + slash + 1
	}

	// 1. Exact edge
	for e := t.nodes[node].ExactHead; e >= 0; e = t.edges[e].Next {
		if t.edges[e].Segment == seg {
			child := t.edges[e].Child
			if last {
				dst = t.collectTerminal(child, dst)
			} else {
				dst = t.matchRecursive(child, topic, nextOff, depth+1, isDollar, dst)
			}
			break
		}
	}

	// 2. '+' wildcard edge (cannot match root '$'-prefixed topic per §4.7.2)
	if t.nodes[node].PlusChild >= 0 && !(depth == 0 && isDollar) {
		child := t.nodes[node].PlusChild
		if last {
			dst = t.collectTerminal(child, dst)
		} else {
			dst = t.matchRecursive(child, topic, nextOff, depth+1, isDollar, dst)
		}
	}

	return dst
}

func (t *TopicTrie) collectTerminal(node int32, dst []RouteMatch) []RouteMatch {
	for s := t.nodes[node].SubHead; s >= 0; s = t.subs[s].Next {
		if t.subs[s].Sub.Active {
			dst = t.recordCandidate(dst, t.subs[s].Sub)
		}
	}
	// Note: "sport/#" ALSO matches "sport" itself (§4.7.1.2)!
	for s := t.nodes[node].HashSub; s >= 0; s = t.subs[s].Next {
		if t.subs[s].Sub.Active {
			dst = t.recordCandidate(dst, t.subs[s].Sub)
		}
	}
	return dst
}

func (t *TopicTrie) recordCandidate(dst []RouteMatch, sub SubBinding) []RouteMatch {
	m := RouteMatch{
		ClientIdx:   sub.ClientIdx,
		MaxQoS:      sub.MaxQoS,
		NoLocal:     sub.NoLocal,
		RetainAsPub: sub.RetainAsPub,
		SubID:       sub.SubID,
	}
	if sub.ShareGroup == "" {
		return append(dst, m)
	}
	idx := -1
	for i := 0; i < t.shareCount; i++ {
		if t.shares[i].Name == sub.ShareGroup {
			idx = i
			break
		}
	}
	if idx < 0 {
		if t.shareCount >= MaxShareGroups {
			return dst
		}
		idx = t.shareCount
		t.shareCount++
		t.shares[idx].Name = sub.ShareGroup
		t.shares[idx].RR = 0
		t.shares[idx].CandCount = 0
	}
	sg := &t.shares[idx]
	if sg.CandCount < MaxShareCands {
		sg.Cands[sg.CandCount] = m
		sg.CandCount++
	}
	return dst
}

// Match returns all matching RouteMatch recipients (deduplicated per non-shared client + 1 round-robin pick per $share group).
func (t *TopicTrie) Match(topic string, dst []RouteMatch) []RouteMatch {
	dst = dst[:0]
	if !ValidPublishTopic(topic) {
		return dst
	}
	for i := 0; i < t.shareCount; i++ {
		t.shares[i].CandCount = 0
	}
	isDollar := topic[0] == '$'
	dst = t.matchRecursive(0, topic, 0, 0, isDollar, dst)

	// Pick one subscriber round-robin per shared subscription group in deterministic registration order
	for i := 0; i < t.shareCount; i++ {
		sg := &t.shares[i]
		if sg.CandCount == 0 {
			continue
		}
		pick := sg.Cands[int(sg.RR)%sg.CandCount]
		sg.RR++
		dst = append(dst, pick)
	}
	return dst
}

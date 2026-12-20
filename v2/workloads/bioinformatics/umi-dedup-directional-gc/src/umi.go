package main

import "sort"

const (
	MaxBundleUMIs  = 512
	MaxTrieNodes   = 8192
	MaxReadsTotal  = 16384
	MaxEdgesPerUMI = 48
)

type UmiEntry struct {
	Code  uint32
	Count uint32
}

type umiEntrySlice []UmiEntry

func (s umiEntrySlice) Len() int { return len(s) }
func (s umiEntrySlice) Less(i, j int) bool {
	if s[i].Count != s[j].Count {
		return s[i].Count > s[j].Count
	}
	return s[i].Code < s[j].Code
}
func (s umiEntrySlice) Swap(i, j int) { s[i], s[j] = s[j], s[i] }

type TrieNode struct {
	Child  [4]int32
	UmiIdx int32
}

type ReadRecord struct {
	LocusKey uint64 // (chrom << 40) | (pos << 8) | (strand << 7) | gene_id
	UmiCode  uint32
}

type DedupStats struct {
	InputReads        uint32
	UniqueUMIs        uint32
	DedupMolecules    uint32
	SingletonClusters uint32
	DirectedEdges     uint32
	MaxClusterSize    uint32
	ClusterChecksum   uint64
}

type UmiEngine struct {
	trie      [MaxTrieNodes]TrieNode
	trieUsed  int32
	entries   [MaxBundleUMIs]UmiEntry
	numUMIs   int
	visited   [MaxBundleUMIs]bool
	queue     [MaxBundleUMIs]int
	neighbors [MaxBundleUMIs]int
	reads     [MaxReadsTotal]ReadRecord
}

func (e *UmiEngine) resetTrie() {
	e.trieUsed = 1
	e.trie[0] = TrieNode{Child: [4]int32{-1, -1, -1, -1}, UmiIdx: -1}
}

func (e *UmiEngine) allocNode() int32 {
	if e.trieUsed >= MaxTrieNodes {
		return -1
	}
	id := e.trieUsed
	e.trieUsed++
	e.trie[id] = TrieNode{Child: [4]int32{-1, -1, -1, -1}, UmiIdx: -1}
	return id
}

func (e *UmiEngine) trieInsert(code uint32, umiLen int, idx int32) {
	cur := int32(0)
	for pos := umiLen - 1; pos >= 0; pos-- {
		base := (code >> uint(pos*2)) & 3
		nxt := e.trie[cur].Child[base]
		if nxt < 0 {
			nxt = e.allocNode()
			if nxt < 0 {
				return
			}
			e.trie[cur].Child[base] = nxt
		}
		cur = nxt
	}
	e.trie[cur].UmiIdx = idx
}

func (e *UmiEngine) trieFindHamming1(
	node int32,
	pos int,
	code uint32,
	mismatches int,
	outCount *int,
) {
	if node < 0 {
		return
	}
	if pos < 0 {
		if mismatches == 1 && e.trie[node].UmiIdx >= 0 {
			if *outCount < MaxBundleUMIs {
				e.neighbors[*outCount] = int(e.trie[node].UmiIdx)
				*outCount++
			}
		}
		return
	}
	targetBase := int((code >> uint(pos*2)) & 3)
	for b := 0; b < 4; b++ {
		child := e.trie[node].Child[b]
		if child < 0 {
			continue
		}
		if b == targetBase {
			e.trieFindHamming1(child, pos-1, code, mismatches, outCount)
		} else if mismatches == 0 {
			e.trieFindHamming1(child, pos-1, code, 1, outCount)
		}
	}
}

func hammingDistance2Bit(a, b uint32, umiLen int) int {
	diff := a ^ b
	d := 0
	for i := 0; i < umiLen; i++ {
		if (diff & 3) != 0 {
			d++
		}
		diff >>= 2
	}
	return d
}

// DedupBundle runs UMI-tools directional deduplication on `e.entries[0:n]`.
// Entries are sorted descending by Count, tie-broken ascending by Code.
func (e *UmiEngine) DedupBundle(n int, umiLen int) DedupStats {
	var st DedupStats
	if n <= 0 {
		return st
	}
	if n > MaxBundleUMIs {
		n = MaxBundleUMIs
	}
	e.numUMIs = n
	st.UniqueUMIs = uint32(n)

	slice := umiEntrySlice(e.entries[:n])
	sort.Sort(slice)

	e.resetTrie()
	for i := 0; i < n; i++ {
		st.InputReads += e.entries[i].Count
		e.visited[i] = false
		e.trieInsert(e.entries[i].Code, umiLen, int32(i))
	}

	h := uint64(14695981039346656037)
	for root := 0; root < n; root++ {
		if e.visited[root] {
			continue
		}
		e.visited[root] = true
		st.DedupMolecules++

		qHead := 0
		qTail := 0
		e.queue[qTail] = root
		qTail++

		clusterReads := uint32(0)
		clusterNodes := uint32(0)

		for qHead < qTail {
			u := e.queue[qHead]
			qHead++
			clusterNodes++
			clusterReads += e.entries[u].Count

			cntU := int64(e.entries[u].Count)
			nFound := 0
			e.trieFindHamming1(0, umiLen-1, e.entries[u].Code, 0, &nFound)

			// Sort neighbor indices for deterministic traversal order
			if nFound > 1 {
				nbSlice := e.neighbors[:nFound]
				sort.Ints(nbSlice)
			}

			for k := 0; k < nFound; k++ {
				v := e.neighbors[k]
				if e.visited[v] {
					continue
				}
				cntV := int64(e.entries[v].Count)
				// UMI-tools directional criterion: count_a >= 2 * count_b - 1
				if cntU >= 2*cntV-1 {
					e.visited[v] = true
					st.DirectedEdges++
					e.queue[qTail] = v
					qTail++
				}
			}
		}

		if clusterNodes == 1 {
			st.SingletonClusters++
		}
		if clusterNodes > st.MaxClusterSize {
			st.MaxClusterSize = clusterNodes
		}

		h ^= uint64(e.entries[root].Code)
		h *= 1099511628211
		h ^= (uint64(clusterReads) << 32) | uint64(clusterNodes)
		h *= 1099511628211
	}

	st.ClusterChecksum = h
	return st
}

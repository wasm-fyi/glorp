package main

import (
	"encoding/binary"
	"hash/fnv"
	"sort"
)

type readRecordSlice []ReadRecord

func (s readRecordSlice) Len() int { return len(s) }
func (s readRecordSlice) Less(i, j int) bool {
	if s[i].LocusKey != s[j].LocusKey {
		return s[i].LocusKey < s[j].LocusKey
	}
	return s[i].UmiCode < s[j].UmiCode
}
func (s readRecordSlice) Swap(i, j int) { s[i], s[j] = s[j], s[i] }

var gEngine UmiEngine

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func encodeUmiStr(s string) uint32 {
	var code uint32
	for i := 0; i < len(s); i++ {
		var b uint32
		switch s[i] {
		case 'A':
			b = 0
		case 'C':
			b = 1
		case 'G':
			b = 2
		case 'T':
			b = 3
		}
		code = (code << 2) | b
	}
	return code
}

func runKat() bool {
	const L = 10

	// 1. Directional boundary: count_a == 2*count_b - 1 (9 >= 2*5 - 1) -> merges into 1 molecule
	gEngine.entries[0] = UmiEntry{Code: encodeUmiStr("ACGTACGTAC"), Count: 9}
	gEngine.entries[1] = UmiEntry{Code: encodeUmiStr("ACGTACGTAG"), Count: 5}
	st := gEngine.DedupBundle(2, L)
	if st.DedupMolecules != 1 || st.DirectedEdges != 1 {
		return false
	}

	// 2. Just below boundary: 8 < 2*5 - 1 -> 2 distinct molecules
	gEngine.entries[0] = UmiEntry{Code: encodeUmiStr("ACGTACGTAC"), Count: 8}
	gEngine.entries[1] = UmiEntry{Code: encodeUmiStr("ACGTACGTAG"), Count: 5}
	st = gEngine.DedupBundle(2, L)
	if st.DedupMolecules != 2 || st.DirectedEdges != 0 {
		return false
	}

	// 3. Multi-hop directional chain: A(24) -> B(12) -> C(6) -> 1 molecule
	gEngine.entries[0] = UmiEntry{Code: encodeUmiStr("TTTTTTTTTT"), Count: 24}
	gEngine.entries[1] = UmiEntry{Code: encodeUmiStr("TTTTTTTTTA"), Count: 12}
	gEngine.entries[2] = UmiEntry{Code: encodeUmiStr("TTTTTTTTCA"), Count: 6}
	st = gEngine.DedupBundle(3, L)
	if st.DedupMolecules != 1 || st.MaxClusterSize != 3 {
		return false
	}

	// 4. Two parent UMIs sharing a child C at HD=1: directional traversal keeps 2 molecules
	gEngine.entries[0] = UmiEntry{Code: encodeUmiStr("AAAAAAAAAA"), Count: 15}
	gEngine.entries[1] = UmiEntry{Code: encodeUmiStr("AAAAAAAACC"), Count: 14}
	gEngine.entries[2] = UmiEntry{Code: encodeUmiStr("AAAAAAAAAC"), Count: 2}
	st = gEngine.DedupBundle(3, L)
	if st.DedupMolecules != 2 {
		return false
	}

	// 5. Equal counts > 1 at HD=1: 4 < 2*4 - 1 -> remain separate
	gEngine.entries[0] = UmiEntry{Code: encodeUmiStr("CCCCCCCCCC"), Count: 4}
	gEngine.entries[1] = UmiEntry{Code: encodeUmiStr("CCCCCCCCCA"), Count: 4}
	st = gEngine.DedupBundle(2, L)
	if st.DedupMolecules != 2 {
		return false
	}

	return true
}

func mutateUmi1(rng *uint64, code uint32, umiLen int) uint32 {
	pos := int(splitmix64(rng) % uint64(umiLen))
	delta := uint32(1 + (splitmix64(rng) % 3))
	shift := uint(pos * 2)
	orig := (code >> shift) & 3
	mut := (orig + delta) & 3
	return (code & ^(uint32(3) << shift)) | (mut << shift)
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !runKat() {
		return 0xDEAD0001
	}

	rng := uint64(0x6A09E667F3BCC909)
	const umiLen = 12
	const umiMask = uint32((1 << (umiLen * 2)) - 1)
	const numLoci = 180

	// Synthesize realistic single-cell reads with PCR amplification + sequencing errors
	totalReads := 0
	var trueUMIs [48]uint32
	for locus := 0; locus < numLoci && totalReads+96 <= MaxReadsTotal; locus++ {
		chrom := uint64(locus % 6)
		pos := uint64(10000 + locus*137)
		strand := uint64(locus & 1)
		gene := uint64(locus & 0x7F)
		locusKey := (chrom << 40) | (pos << 8) | (strand << 7) | gene

		nMolecules := 6 + int(splitmix64(&rng)%22)
		for m := 0; m < nMolecules; m++ {
			trueUMIs[m] = uint32(splitmix64(&rng)) & umiMask
		}

		// Amplify each true molecule with skewed PCR counts + 1-bp and 2-bp errors
		for m := 0; m < nMolecules && totalReads < MaxReadsTotal; m++ {
			pcrCopies := 2 + int(splitmix64(&rng)%14)
			if (splitmix64(&rng) & 7) == 0 {
				pcrCopies += 12
			}
			for c := 0; c < pcrCopies && totalReads < MaxReadsTotal; c++ {
				umi := trueUMIs[m]
				errRoll := splitmix64(&rng) % 100
				if errRoll < 11 {
					umi = mutateUmi1(&rng, umi, umiLen)
				} else if errRoll == 11 {
					umi = mutateUmi1(&rng, mutateUmi1(&rng, umi, umiLen), umiLen)
				}
				gEngine.reads[totalReads] = ReadRecord{LocusKey: locusKey, UmiCode: umi}
				totalReads++
			}
		}
	}

	// Sort reads by (LocusKey, UmiCode) to group into genomic bundles
	readSlice := readRecordSlice(gEngine.reads[:totalReads])
	sort.Sort(readSlice)

	h := fnv.New64a()
	var buf [8]byte

	idx := 0
	totalDedup := uint32(0)
	totalUnique := uint32(0)
	for idx < totalReads {
		locus := readSlice[idx].LocusKey
		nEnt := 0
		for idx < totalReads && readSlice[idx].LocusKey == locus {
			u := readSlice[idx].UmiCode
			cnt := uint32(0)
			for idx < totalReads && readSlice[idx].LocusKey == locus && readSlice[idx].UmiCode == u {
				cnt++
				idx++
			}
			if nEnt < MaxBundleUMIs {
				gEngine.entries[nEnt] = UmiEntry{Code: u, Count: cnt}
				nEnt++
			}
		}

		st := gEngine.DedupBundle(nEnt, umiLen)
		totalDedup += st.DedupMolecules
		totalUnique += st.UniqueUMIs

		binary.LittleEndian.PutUint64(buf[:], st.ClusterChecksum)
		h.Write(buf[:])
		binary.LittleEndian.PutUint32(buf[:4], (st.DedupMolecules<<16)|st.UniqueUMIs)
		binary.LittleEndian.PutUint32(buf[4:8], (st.DirectedEdges<<16)|st.MaxClusterSize)
		h.Write(buf[:])
	}

	binary.LittleEndian.PutUint32(buf[:4], totalDedup)
	binary.LittleEndian.PutUint32(buf[4:8], totalUnique)
	h.Write(buf[:])
	return h.Sum64()
}

func main() {}

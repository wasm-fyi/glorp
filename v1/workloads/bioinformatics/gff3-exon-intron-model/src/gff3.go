package main

import (
	"bytes"
	"encoding/binary"
)

type FeatureKind uint8

const (
	KindOther FeatureKind = iota
	KindGene
	KindMRNA
	KindExon
	KindCDS
	KindFivePrimeUTR
	KindThreePrimeUTR
)

type StrSpan struct {
	Off uint32
	Len uint16
}

type GFFFeature struct {
	SeqID   StrSpan
	Kind    FeatureKind
	Start   int32
	End     int32
	Strand  int8
	Phase   int8
	ID      StrSpan
	Parents [2]StrSpan
	NParent uint8
}

type TranscriptSummary struct {
	MRNAIdx       int
	ExonCount     int
	IntronCount   int
	CDSCount      int
	SplicedLen    int32
	IntronLen     int32
	CDSLen        int32
	UTR5Len       int32
	UTR3Len       int32
	PhaseErrors   int
	FrameComplete bool
}

const (
	fnvOffset64 = 14695981039346656037
	fnvPrime64  = 1099511628211
	idTableCap  = 2048
	maxFeatures = 1536
	maxChildren = 4096
)

type IDEntry struct {
	Key  StrSpan
	Idx  int32
	Used bool
}

type IDHashIndex struct {
	Buckets [idTableCap]IDEntry
	Count   int
}

type ChildLink struct {
	ChildIdx int32
	Next     int32
}

type GFF3Model struct {
	StrPool    [32768]byte
	StrLen     int
	Features   [maxFeatures]GFFFeature
	NumFeat    int
	Index      IDHashIndex
	HeadChild  [maxFeatures]int32
	Links      [maxChildren]ChildLink
	NumLinks   int
	ExonBuf    [64]GFFFeature
	CDSBuf     [64]GFFFeature
	Summaries  [256]TranscriptSummary
	NumSummary int
	Regions    int
	Invalid    int
}

func bytesEq(a, b []byte) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

func bytesEqStr(a []byte, s string) bool {
	if len(a) != len(s) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if a[i] != s[i] {
			return false
		}
	}
	return true
}

func bytesHasPrefixStr(a []byte, p string) bool {
	if len(a) < len(p) {
		return false
	}
	for i := 0; i < len(p); i++ {
		if a[i] != p[i] {
			return false
		}
	}
	return true
}

func fnvBytes(h uint64, b []byte) uint64 {
	for i := 0; i < len(b); i++ {
		h ^= uint64(b[i])
		h *= fnvPrime64
	}
	return h
}

func (m *GFF3Model) Reset() {
	m.StrLen = 0
	m.NumFeat = 0
	m.NumLinks = 0
	m.NumSummary = 0
	m.Regions = 0
	m.Invalid = 0
	for i := range m.Index.Buckets {
		m.Index.Buckets[i] = IDEntry{}
	}
	m.Index.Count = 0
	for i := range m.HeadChild {
		m.HeadChild[i] = -1
	}
}

func (m *GFF3Model) spanBytes(s StrSpan) []byte {
	return m.StrPool[s.Off : uint32(s.Off)+uint32(s.Len)]
}

func hexVal(c byte) int {
	switch {
	case c >= '0' && c <= '9':
		return int(c - '0')
	case c >= 'a' && c <= 'f':
		return int(c-'a') + 10
	case c >= 'A' && c <= 'F':
		return int(c-'A') + 10
	default:
		return -1
	}
}

func (m *GFF3Model) internUnescaped(raw []byte) StrSpan {
	if len(raw) == 0 {
		return StrSpan{}
	}
	start := m.StrLen
	for i := 0; i < len(raw) && m.StrLen < len(m.StrPool); i++ {
		if raw[i] == '%' && i+2 < len(raw) {
			hi := hexVal(raw[i+1])
			lo := hexVal(raw[i+2])
			if hi >= 0 && lo >= 0 {
				m.StrPool[m.StrLen] = byte(hi<<4 | lo)
				m.StrLen++
				i += 2
				continue
			}
		}
		m.StrPool[m.StrLen] = raw[i]
		m.StrLen++
	}
	return StrSpan{Off: uint32(start), Len: uint16(m.StrLen - start)}
}

func (m *GFF3Model) insertID(key StrSpan, featIdx int32) {
	if key.Len == 0 {
		return
	}
	kb := m.spanBytes(key)
	mask := uint64(idTableCap - 1)
	pos := fnvBytes(fnvOffset64, kb) & mask
	for step := 0; step < idTableCap; step++ {
		e := &m.Index.Buckets[pos]
		if !e.Used {
			e.Key = key
			e.Idx = featIdx
			e.Used = true
			m.Index.Count++
			return
		}
		if bytesEq(m.spanBytes(e.Key), kb) {
			e.Idx = featIdx
			return
		}
		pos = (pos + 1) & mask
	}
}

func (m *GFF3Model) lookupID(key StrSpan) (int32, bool) {
	if key.Len == 0 {
		return -1, false
	}
	kb := m.spanBytes(key)
	mask := uint64(idTableCap - 1)
	pos := fnvBytes(fnvOffset64, kb) & mask
	for step := 0; step < idTableCap; step++ {
		e := &m.Index.Buckets[pos]
		if !e.Used {
			return -1, false
		}
		if bytesEq(m.spanBytes(e.Key), kb) {
			return e.Idx, true
		}
		pos = (pos + 1) & mask
	}
	return -1, false
}

func parseKindBytes(s []byte) FeatureKind {
	switch {
	case bytesEqStr(s, "gene"):
		return KindGene
	case bytesEqStr(s, "mRNA") || bytesEqStr(s, "transcript"):
		return KindMRNA
	case bytesEqStr(s, "exon"):
		return KindExon
	case bytesEqStr(s, "CDS"):
		return KindCDS
	case bytesEqStr(s, "five_prime_UTR"):
		return KindFivePrimeUTR
	case bytesEqStr(s, "three_prime_UTR"):
		return KindThreePrimeUTR
	default:
		return KindOther
	}
}

func parsePosInt32Bytes(s []byte) (int32, bool) {
	if len(s) == 0 {
		return 0, false
	}
	var v int32
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c < '0' || c > '9' {
			return 0, false
		}
		v = v*10 + int32(c-'0')
	}
	return v, true
}

func (m *GFF3Model) parseAttributes(attrCol []byte, feat *GFFFeature) {
	rest := attrCol
	for len(rest) > 0 {
		semi := bytes.IndexByte(rest, ';')
		var tok []byte
		if semi < 0 {
			tok = rest
			rest = nil
		} else {
			tok = rest[:semi]
			rest = rest[semi+1:]
		}
		if len(tok) == 0 {
			continue
		}
		eq := bytes.IndexByte(tok, '=')
		if eq <= 0 {
			continue
		}
		k := tok[:eq]
		v := tok[eq+1:]
		if bytesEqStr(k, "ID") {
			feat.ID = m.internUnescaped(v)
		} else if bytesEqStr(k, "Parent") {
			pRest := v
			for len(pRest) > 0 && feat.NParent < 2 {
				comma := bytes.IndexByte(pRest, ',')
				var pid []byte
				if comma < 0 {
					pid = pRest
					pRest = nil
				} else {
					pid = pRest[:comma]
					pRest = pRest[comma+1:]
				}
				if len(pid) > 0 {
					feat.Parents[feat.NParent] = m.internUnescaped(pid)
					feat.NParent++
				}
			}
		}
	}
}

func (m *GFF3Model) addChild(parentIdx, childIdx int32) {
	if parentIdx < 0 || int(parentIdx) >= m.NumFeat || m.NumLinks >= maxChildren {
		return
	}
	li := int32(m.NumLinks)
	m.Links[li] = ChildLink{
		ChildIdx: childIdx,
		Next:     m.HeadChild[parentIdx],
	}
	m.HeadChild[parentIdx] = li
	m.NumLinks++
}

func (m *GFF3Model) Parse(doc []byte) {
	pos := 0
	n := len(doc)
	for pos < n {
		nl := bytes.IndexByte(doc[pos:], '\n')
		var line []byte
		if nl < 0 {
			line = doc[pos:]
			pos = n
		} else {
			line = doc[pos : pos+nl]
			pos += nl + 1
		}
		if len(line) == 0 {
			continue
		}
		if line[len(line)-1] == '\r' {
			line = line[:len(line)-1]
			if len(line) == 0 {
				continue
			}
		}
		if line[0] == '#' {
			if bytesHasPrefixStr(line, "##sequence-region") {
				m.Regions++
			}
			continue
		}
		if m.NumFeat >= maxFeatures {
			break
		}
		var cols [9][]byte
		colIdx := 0
		rem := line
		for colIdx < 8 {
			tab := bytes.IndexByte(rem, '\t')
			if tab < 0 {
				break
			}
			cols[colIdx] = rem[:tab]
			rem = rem[tab+1:]
			colIdx++
		}
		if colIdx != 8 {
			m.Invalid++
			continue
		}
		cols[8] = rem

		st, ok1 := parsePosInt32Bytes(cols[3])
		en, ok2 := parsePosInt32Bytes(cols[4])
		if !ok1 || !ok2 || st <= 0 || en < st {
			m.Invalid++
			continue
		}
		var strand int8 = 1
		if len(cols[6]) == 1 && cols[6][0] == '-' {
			strand = -1
		}
		var phase int8 = -1
		if len(cols[7]) == 1 && cols[7][0] >= '0' && cols[7][0] <= '2' {
			phase = int8(cols[7][0] - '0')
		}

		f := GFFFeature{
			SeqID:  m.internUnescaped(cols[0]),
			Kind:   parseKindBytes(cols[2]),
			Start:  st,
			End:    en,
			Strand: strand,
			Phase:  phase,
		}
		m.parseAttributes(cols[8], &f)

		fi := int32(m.NumFeat)
		m.Features[fi] = f
		m.NumFeat++
		if f.ID.Len > 0 {
			m.insertID(f.ID, fi)
		}
	}

	for i := 0; i < m.NumFeat; i++ {
		f := &m.Features[i]
		for p := uint8(0); p < f.NParent; p++ {
			if pIdx, ok := m.lookupID(f.Parents[p]); ok {
				m.addChild(pIdx, int32(i))
			} else {
				m.Invalid++
			}
		}
	}
}

func sortFeaturesByStart(s []GFFFeature) {
	for i := 1; i < len(s); i++ {
		cur := s[i]
		j := i - 1
		for j >= 0 && s[j].Start > cur.Start {
			s[j+1] = s[j]
			j--
		}
		s[j+1] = cur
	}
}

func (m *GFF3Model) AnalyzeTranscripts() (int, uint64) {
	geneCount := 0
	h := uint64(fnvOffset64)

	for gi := 0; gi < m.NumFeat; gi++ {
		g := &m.Features[gi]
		if g.Kind != KindGene {
			continue
		}
		geneCount++
		for link := m.HeadChild[gi]; link >= 0; link = m.Links[link].Next {
			mi := int(m.Links[link].ChildIdx)
			mrna := &m.Features[mi]
			if mrna.Kind != KindMRNA {
				continue
			}

			nExon := 0
			nCDS := 0
			var utr5Explicit, utr3Explicit int32

			for cl := m.HeadChild[mi]; cl >= 0; cl = m.Links[cl].Next {
				cf := m.Features[m.Links[cl].ChildIdx]
				switch cf.Kind {
				case KindExon:
					if nExon < len(m.ExonBuf) {
						m.ExonBuf[nExon] = cf
						nExon++
					}
				case KindCDS:
					if nCDS < len(m.CDSBuf) {
						m.CDSBuf[nCDS] = cf
						nCDS++
					}
				case KindFivePrimeUTR:
					utr5Explicit += cf.End - cf.Start + 1
				case KindThreePrimeUTR:
					utr3Explicit += cf.End - cf.Start + 1
				}
			}

			exons := m.ExonBuf[:nExon]
			sortFeaturesByStart(exons)
			cds := m.CDSBuf[:nCDS]
			sortFeaturesByStart(cds)

			var splicedLen, intronLen int32
			for i := 0; i < nExon; i++ {
				splicedLen += exons[i].End - exons[i].Start + 1
				if i > 0 && exons[i].Start > exons[i-1].End+1 {
					intronLen += exons[i].Start - exons[i-1].End - 1
				}
			}

			var cdsLen int32
			phaseErrors := 0
			if nCDS > 0 {
				var expectedPhase int8 = 0
				if mrna.Strand >= 0 {
					for i := 0; i < nCDS; i++ {
						segLen := cds[i].End - cds[i].Start + 1
						cdsLen += segLen
						if cds[i].Phase < 0 || (i > 0 && cds[i].Phase != expectedPhase) {
							phaseErrors++
						}
						ph := cds[i].Phase
						if ph < 0 {
							ph = 0
						}
						rem := (segLen - int32(ph)) % 3
						if rem < 0 {
							rem += 3
						}
						expectedPhase = int8((3 - rem) % 3)
					}
				} else {
					for i := nCDS - 1; i >= 0; i-- {
						segLen := cds[i].End - cds[i].Start + 1
						cdsLen += segLen
						if cds[i].Phase < 0 || (i < nCDS-1 && cds[i].Phase != expectedPhase) {
							phaseErrors++
						}
						ph := cds[i].Phase
						if ph < 0 {
							ph = 0
						}
						rem := (segLen - int32(ph)) % 3
						if rem < 0 {
							rem += 3
						}
						expectedPhase = int8((3 - rem) % 3)
					}
				}
			}

			utr5 := utr5Explicit
			utr3 := utr3Explicit
			if utr5 == 0 && utr3 == 0 && nExon > 0 && nCDS > 0 {
				cdsMin := cds[0].Start
				cdsMax := cds[nCDS-1].End
				var leftUTR, rightUTR int32
				for i := 0; i < nExon; i++ {
					es, ee := exons[i].Start, exons[i].End
					if es < cdsMin {
						hi := ee
						if cdsMin-1 < hi {
							hi = cdsMin - 1
						}
						if hi >= es {
							leftUTR += hi - es + 1
						}
					}
					if ee > cdsMax {
						lo := es
						if cdsMax+1 > lo {
							lo = cdsMax + 1
						}
						if ee >= lo {
							rightUTR += ee - lo + 1
						}
					}
				}
				if mrna.Strand >= 0 {
					utr5 = leftUTR
					utr3 = rightUTR
				} else {
					utr5 = rightUTR
					utr3 = leftUTR
				}
			}

			intronCount := 0
			if nExon > 1 {
				intronCount = nExon - 1
			}
			frameComplete := cdsLen > 0 && (cdsLen%3 == 0) && phaseErrors == 0

			sum := TranscriptSummary{
				MRNAIdx:       mi,
				ExonCount:     nExon,
				IntronCount:   intronCount,
				CDSCount:      nCDS,
				SplicedLen:    splicedLen,
				IntronLen:     intronLen,
				CDSLen:        cdsLen,
				UTR5Len:       utr5,
				UTR3Len:       utr3,
				PhaseErrors:   phaseErrors,
				FrameComplete: frameComplete,
			}
			if m.NumSummary < len(m.Summaries) {
				m.Summaries[m.NumSummary] = sum
				m.NumSummary++
			}

			var buf [4]byte
			vals := [10]int32{
				int32(sum.ExonCount),
				int32(sum.IntronCount),
				int32(sum.CDSCount),
				sum.SplicedLen,
				sum.IntronLen,
				sum.CDSLen,
				sum.UTR5Len,
				sum.UTR3Len,
				int32(sum.PhaseErrors),
				0,
			}
			if sum.FrameComplete {
				vals[9] = 1
			}
			for _, v := range vals {
				binary.LittleEndian.PutUint32(buf[:], uint32(v))
				h = fnvBytes(h, buf[:])
			}
			h = fnvBytes(h, m.spanBytes(mrna.ID))
			h = fnvBytes(h, m.spanBytes(g.ID))
		}
	}

	var tail [6]byte
	binary.LittleEndian.PutUint16(tail[0:2], uint16(geneCount))
	tail[2] = byte(m.Regions)
	tail[3] = byte(m.Invalid)
	binary.LittleEndian.PutUint16(tail[4:6], uint16(m.NumFeat))
	h = fnvBytes(h, tail[:])
	return geneCount, h
}

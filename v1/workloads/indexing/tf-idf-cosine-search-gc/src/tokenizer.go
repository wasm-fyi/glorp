package main

const (
	MaxTerms   = 1024 // VocabCap must be power of 2
	VocabCap   = 2048
	VocabMask  = VocabCap - 1
	MaxTermLen = 24
)

type TermEntry struct {
	name    [MaxTermLen]byte
	nameLen uint8
	hash    uint64
	df      uint32
	idf     float64
	termID  int32
	used    bool
}

type VocabTable struct {
	slots    [VocabCap]TermEntry
	idToSlot [MaxTerms]int32
	numTerms int32
}

func (v *VocabTable) Reset() {
	for i := 0; i < VocabCap; i++ {
		v.slots[i].used = false
		v.slots[i].df = 0
		v.slots[i].idf = 0
		v.slots[i].termID = -1
	}
	v.numTerms = 0
}

func hashToken(tok []byte) uint64 {
	var h uint64 = 14695981039346656037
	for i := 0; i < len(tok); i++ {
		h ^= uint64(tok[i])
		h *= 1099511628211
	}
	return h
}

func bytesMatch(a []byte, b []byte) bool {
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

func (v *VocabTable) Intern(tok []byte, insert bool) int32 {
	if len(tok) == 0 {
		return -1
	}
	if len(tok) > MaxTermLen {
		tok = tok[:MaxTermLen]
	}
	h := hashToken(tok)
	idx := int(h) & VocabMask
	for probe := 0; probe < VocabCap; probe++ {
		sl := &v.slots[idx]
		if !sl.used {
			if !insert || v.numTerms >= MaxTerms {
				return -1
			}
			tid := v.numTerms
			v.numTerms++
			sl.used = true
			sl.hash = h
			sl.nameLen = uint8(len(tok))
			for i := 0; i < len(tok); i++ {
				sl.name[i] = tok[i]
			}
			sl.df = 0
			sl.idf = 0
			sl.termID = tid
			v.idToSlot[tid] = int32(idx)
			return tid
		}
		if sl.hash == h && int(sl.nameLen) == len(tok) {
			if bytesMatch(sl.name[:sl.nameLen], tok) {
				return sl.termID
			}
		}
		idx = (idx + 1) & VocabMask
	}
	return -1
}

func (v *VocabTable) SlotOf(tid int32) *TermEntry {
	return &v.slots[v.idToSlot[tid]]
}

func toLowerASCII(c byte) byte {
	if c >= 'A' && c <= 'Z' {
		return c + ('a' - 'A')
	}
	return c
}

func isAlnumASCII(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
}

func isStopWord(tok []byte) bool {
	if len(tok) == 3 {
		if (tok[0] == 't' && tok[1] == 'h' && tok[2] == 'e') ||
			(tok[0] == 'a' && tok[1] == 'n' && tok[2] == 'd') ||
			(tok[0] == 'f' && tok[1] == 'o' && tok[2] == 'r') ||
			(tok[0] == 'n' && tok[1] == 'o' && tok[2] == 't') ||
			(tok[0] == 'v' && tok[1] == 'i' && tok[2] == 'a') {
			return true
		}
	} else if len(tok) == 4 {
		if (tok[0] == 'w' && tok[1] == 'i' && tok[2] == 't' && tok[3] == 'h') ||
			(tok[0] == 'f' && tok[1] == 'r' && tok[2] == 'o' && tok[3] == 'm') ||
			(tok[0] == 't' && tok[1] == 'h' && tok[2] == 'i' && tok[3] == 's') ||
			(tok[0] == 't' && tok[1] == 'h' && tok[2] == 'a' && tok[3] == 't') {
			return true
		}
	}
	return false
}

type DocTermTF struct {
	TermID int32
	TF     uint32
}

func tokenizeCount(text []byte, vocab *VocabTable, insertNew bool, out *[128]DocTermTF) int {
	n := len(text)
	cnt := 0
	var tokBuf [MaxTermLen]byte

	i := 0
	for i < n {
		if !isAlnumASCII(text[i]) {
			i++
			continue
		}
		tLen := 0
		for i < n && isAlnumASCII(text[i]) {
			if tLen < MaxTermLen {
				tokBuf[tLen] = toLowerASCII(text[i])
				tLen++
			}
			i++
		}
		if tLen < 2 {
			continue
		}
		if isStopWord(tokBuf[:tLen]) {
			continue
		}
		tid := vocab.Intern(tokBuf[:tLen], insertNew)
		if tid < 0 {
			continue
		}
		found := false
		for k := 0; k < cnt; k++ {
			if out[k].TermID == tid {
				out[k].TF++
				found = true
				break
			}
		}
		if !found && cnt < len(out) {
			out[cnt] = DocTermTF{TermID: tid, TF: 1}
			cnt++
		}
	}
	return cnt
}

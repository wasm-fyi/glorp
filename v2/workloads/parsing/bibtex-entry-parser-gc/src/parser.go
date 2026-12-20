package main

const (
	MaxMacros    = 64
	MaxEntries   = 128
	MaxFields    = 1024
	MaxAuthors   = 512
	PoolCapacity = 32768
)

type EntryKind uint8

const (
	KindUnknown EntryKind = iota
	KindArticle
	KindInproceedings
	KindBook
	KindTechReport
	KindMisc
)

type Span struct {
	Off uint32
	Len uint32
}

type Macro struct {
	Key Span
	Val Span
}

type Field struct {
	Name Span
	Val  Span
}

type Entry struct {
	Kind       EntryKind
	CiteKey    Span
	FieldStart uint32
	FieldCount uint32
	AuthorOff  uint32
	AuthorCnt  uint32
}

type BibParser struct {
	src        []byte
	pos        int
	pool       [PoolCapacity]byte
	poolLen    uint32
	macros     [MaxMacros]Macro
	macroCount int
	entries    [MaxEntries]Entry
	entryCount int
	fields     [MaxFields]Field
	fieldCount int
	authors    [MaxAuthors]Span
	authorCnt  int
	tmpVal     [4096]byte
	tmpKey     [256]byte
}

var gParser BibParser

func (p *BibParser) Reset(input []byte) {
	p.src = input
	p.pos = 0
	p.poolLen = 0
	p.macroCount = 0
	p.entryCount = 0
	p.fieldCount = 0
	p.authorCnt = 0
}

func toLowerASCII(b byte) byte {
	if b >= 'A' && b <= 'Z' {
		return b + ('a' - 'A')
	}
	return b
}

func isSpace(b byte) bool {
	return b == ' ' || b == '\t' || b == '\r' || b == '\n'
}

func isIdentChar(b byte) bool {
	return (b >= 'a' && b <= 'z') ||
		(b >= 'A' && b <= 'Z') ||
		(b >= '0' && b <= '9') ||
		b == '_' || b == '-' || b == ':' || b == '.' || b == '/' || b == '+'
}

func isDigit(b byte) bool {
	return b >= '0' && b <= '9'
}

func (p *BibParser) internBytes(b []byte, lower bool) Span {
	if uint32(len(b))+p.poolLen > PoolCapacity {
		return Span{0, 0}
	}
	off := p.poolLen
	for i := 0; i < len(b); i++ {
		c := b[i]
		if lower {
			c = toLowerASCII(c)
		}
		p.pool[off+uint32(i)] = c
	}
	p.poolLen += uint32(len(b))
	return Span{Off: off, Len: uint32(len(b))}
}

func (p *BibParser) spanBytes(s Span) []byte {
	return p.pool[s.Off : s.Off+s.Len]
}

func bytesEqualASCII(a, b []byte) bool {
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

func bytesEqualFoldASCII(a []byte, b string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		if toLowerASCII(a[i]) != toLowerASCII(b[i]) {
			return false
		}
	}
	return true
}

func (p *BibParser) lookupMacro(key []byte) (Span, bool) {
	// Normalize key to lowercase in tmpKey
	n := len(key)
	if n > len(p.tmpKey) {
		n = len(p.tmpKey)
	}
	for i := 0; i < n; i++ {
		p.tmpKey[i] = toLowerASCII(key[i])
	}
	needle := p.tmpKey[:n]
	for i := p.macroCount - 1; i >= 0; i-- {
		if bytesEqualASCII(p.spanBytes(p.macros[i].Key), needle) {
			return p.macros[i].Val, true
		}
	}
	return Span{}, false
}

func (p *BibParser) setMacro(key []byte, val Span) {
	kSpan := p.internBytes(key, true)
	for i := 0; i < p.macroCount; i++ {
		if bytesEqualASCII(p.spanBytes(p.macros[i].Key), p.spanBytes(kSpan)) {
			p.macros[i].Val = val
			return
		}
	}
	if p.macroCount < MaxMacros {
		p.macros[p.macroCount] = Macro{Key: kSpan, Val: val}
		p.macroCount++
	}
}

func (p *BibParser) skipWS() {
	for p.pos < len(p.src) {
		b := p.src[p.pos]
		if isSpace(b) {
			p.pos++
			continue
		}
		if b == '%' {
			// Line comment outside/between fields
			for p.pos < len(p.src) && p.src[p.pos] != '\n' {
				p.pos++
			}
			continue
		}
		break
	}
}

func (p *BibParser) readIdent() (int, int, bool) {
	p.skipWS()
	start := p.pos
	for p.pos < len(p.src) && isIdentChar(p.src[p.pos]) {
		p.pos++
	}
	if p.pos == start {
		return start, start, false
	}
	return start, p.pos, true
}

// readBracedRaw reads `{...}` handling nested braces and appends normalized content into dst[outLen:].
func (p *BibParser) readBracedRaw(dst []byte, outLen int) (int, bool) {
	if p.pos >= len(p.src) || p.src[p.pos] != '{' {
		return outLen, false
	}
	p.pos++
	depth := 1
	lastSpace := false
	for p.pos < len(p.src) && depth > 0 {
		ch := p.src[p.pos]
		p.pos++
		if ch == '{' {
			depth++
			if outLen < len(dst) {
				dst[outLen] = ch
				outLen++
			}
			lastSpace = false
		} else if ch == '}' {
			depth--
			if depth > 0 {
				if outLen < len(dst) {
					dst[outLen] = ch
					outLen++
				}
			}
			lastSpace = false
		} else if isSpace(ch) {
			if !lastSpace && outLen < len(dst) {
				dst[outLen] = ' '
				outLen++
			}
			lastSpace = true
		} else {
			if outLen < len(dst) {
				dst[outLen] = ch
				outLen++
			}
			lastSpace = false
		}
	}
	return outLen, depth == 0
}

// readQuotedRaw reads `"..."` where braces `{...}` inside quotes protect inner `"` characters.
func (p *BibParser) readQuotedRaw(dst []byte, outLen int) (int, bool) {
	if p.pos >= len(p.src) || p.src[p.pos] != '"' {
		return outLen, false
	}
	p.pos++
	depth := 0
	lastSpace := false
	for p.pos < len(p.src) {
		ch := p.src[p.pos]
		p.pos++
		if ch == '\\' && p.pos < len(p.src) && p.src[p.pos] == '"' && depth == 0 {
			if outLen < len(dst) {
				dst[outLen] = '"'
				outLen++
			}
			p.pos++
			lastSpace = false
			continue
		}
		if ch == '{' {
			depth++
		} else if ch == '}' && depth > 0 {
			depth--
		} else if ch == '"' && depth == 0 {
			return outLen, true
		}
		if isSpace(ch) {
			if !lastSpace && outLen < len(dst) {
				dst[outLen] = ' '
				outLen++
			}
			lastSpace = true
		} else {
			if outLen < len(dst) {
				dst[outLen] = ch
				outLen++
			}
			lastSpace = false
		}
	}
	return outLen, false
}

// parseFieldValue parses `#`-concatenated BibTeX expressions: `{...}`, `"..."`, numbers, or @string macro names.
func (p *BibParser) parseFieldValue() (Span, bool) {
	outLen := 0
	for {
		p.skipWS()
		if p.pos >= len(p.src) {
			return Span{}, false
		}
		ch := p.src[p.pos]
		var ok bool
		if ch == '{' {
			outLen, ok = p.readBracedRaw(p.tmpVal[:], outLen)
			if !ok {
				return Span{}, false
			}
		} else if ch == '"' {
			outLen, ok = p.readQuotedRaw(p.tmpVal[:], outLen)
			if !ok {
				return Span{}, false
			}
		} else if isDigit(ch) {
			start := p.pos
			for p.pos < len(p.src) && isIdentChar(p.src[p.pos]) {
				if outLen < len(p.tmpVal) {
					p.tmpVal[outLen] = p.src[p.pos]
					outLen++
				}
				p.pos++
			}
			if p.pos == start {
				return Span{}, false
			}
		} else if isIdentChar(ch) {
			s, e, idOk := p.readIdent()
			if !idOk {
				return Span{}, false
			}
			if mSpan, found := p.lookupMacro(p.src[s:e]); found {
				mb := p.spanBytes(mSpan)
				for i := 0; i < len(mb) && outLen < len(p.tmpVal); i++ {
					p.tmpVal[outLen] = mb[i]
					outLen++
				}
			} else {
				for i := s; i < e && outLen < len(p.tmpVal); i++ {
					p.tmpVal[outLen] = p.src[i]
					outLen++
				}
			}
		} else {
			return Span{}, false
		}

		p.skipWS()
		if p.pos < len(p.src) && p.src[p.pos] == '#' {
			p.pos++
			continue
		}
		break
	}
	// Trim leading/trailing space
	lo := 0
	hi := outLen
	for lo < hi && p.tmpVal[lo] == ' ' {
		lo++
	}
	for hi > lo && p.tmpVal[hi-1] == ' ' {
		hi--
	}
	return p.internBytes(p.tmpVal[lo:hi], false), true
}

func classifyEntryKind(name []byte) EntryKind {
	switch {
	case bytesEqualFoldASCII(name, "article"):
		return KindArticle
	case bytesEqualFoldASCII(name, "inproceedings") || bytesEqualFoldASCII(name, "conference"):
		return KindInproceedings
	case bytesEqualFoldASCII(name, "book"):
		return KindBook
	case bytesEqualFoldASCII(name, "techreport"):
		return KindTechReport
	case bytesEqualFoldASCII(name, "misc"):
		return KindMisc
	default:
		return KindUnknown
	}
}

// splitAuthors splits an author/editor field by top-level whitespace-delimited `and` (case-insensitive).
func (p *BibParser) splitAuthors(val Span) (uint32, uint32) {
	b := p.spanBytes(val)
	startIdx := uint32(p.authorCnt)
	cnt := uint32(0)

	segStart := 0
	depth := 0
	i := 0
	for i < len(b) {
		ch := b[i]
		if ch == '{' {
			depth++
			i++
			continue
		}
		if ch == '}' && depth > 0 {
			depth--
			i++
			continue
		}
		if depth == 0 && i+5 <= len(b) && isSpace(b[i]) &&
			toLowerASCII(b[i+1]) == 'a' &&
			toLowerASCII(b[i+2]) == 'n' &&
			toLowerASCII(b[i+3]) == 'd' &&
			isSpace(b[i+4]) {
			// Emit segment [segStart:i]
			lo, hi := segStart, i
			for lo < hi && isSpace(b[lo]) {
				lo++
			}
			for hi > lo && isSpace(b[hi-1]) {
				hi--
			}
			if hi > lo && p.authorCnt < MaxAuthors {
				p.authors[p.authorCnt] = Span{Off: val.Off + uint32(lo), Len: uint32(hi - lo)}
				p.authorCnt++
				cnt++
			}
			i += 5
			for i < len(b) && isSpace(b[i]) {
				i++
			}
			segStart = i
			continue
		}
		i++
	}
	lo, hi := segStart, len(b)
	for lo < hi && isSpace(b[lo]) {
		lo++
	}
	for hi > lo && isSpace(b[hi-1]) {
		hi--
	}
	if hi > lo && p.authorCnt < MaxAuthors {
		p.authors[p.authorCnt] = Span{Off: val.Off + uint32(lo), Len: uint32(hi - lo)}
		p.authorCnt++
		cnt++
	}
	return startIdx, cnt
}

func (p *BibParser) skipBalanced(openChar, closeChar byte) {
	depth := 1
	for p.pos < len(p.src) && depth > 0 {
		ch := p.src[p.pos]
		p.pos++
		if ch == openChar {
			depth++
		} else if ch == closeChar {
			depth--
		}
	}
}

func (p *BibParser) ParseAll() int {
	parsed := 0
	for p.pos < len(p.src) {
		// Seek next '@' outside entries
		if p.src[p.pos] != '@' {
			p.pos++
			continue
		}
		p.pos++
		ks, ke, ok := p.readIdent()
		if !ok {
			continue
		}
		typeName := p.src[ks:ke]
		p.skipWS()
		if p.pos >= len(p.src) {
			break
		}
		openDelim := p.src[p.pos]
		var closeDelim byte
		if openDelim == '{' {
			closeDelim = '}'
		} else if openDelim == '(' {
			closeDelim = ')'
		} else {
			continue
		}
		p.pos++

		if bytesEqualFoldASCII(typeName, "comment") || bytesEqualFoldASCII(typeName, "preamble") {
			p.skipBalanced(openDelim, closeDelim)
			continue
		}

		if bytesEqualFoldASCII(typeName, "string") {
			ms, me, mOk := p.readIdent()
			if mOk {
				p.skipWS()
				if p.pos < len(p.src) && p.src[p.pos] == '=' {
					p.pos++
					if valSpan, vOk := p.parseFieldValue(); vOk {
						p.setMacro(p.src[ms:me], valSpan)
					}
				}
			}
			for p.pos < len(p.src) && p.src[p.pos] != closeDelim {
				p.pos++
			}
			if p.pos < len(p.src) {
				p.pos++
			}
			continue
		}

		kind := classifyEntryKind(typeName)
		cs, ce, cOk := p.readIdent()
		if !cOk {
			p.skipBalanced(openDelim, closeDelim)
			continue
		}
		citeKey := p.internBytes(p.src[cs:ce], false)
		p.skipWS()
		if p.pos < len(p.src) && p.src[p.pos] == ',' {
			p.pos++
		}

		fStart := uint32(p.fieldCount)
		fCnt := uint32(0)
		var authOff, authCnt uint32

		for p.pos < len(p.src) {
			p.skipWS()
			if p.pos >= len(p.src) {
				break
			}
			if p.src[p.pos] == closeDelim {
				p.pos++
				break
			}
			fs, fe, fOk := p.readIdent()
			if !fOk {
				p.pos++
				continue
			}
			p.skipWS()
			if p.pos >= len(p.src) || p.src[p.pos] != '=' {
				continue
			}
			p.pos++
			valSpan, vOk := p.parseFieldValue()
			if !vOk {
				continue
			}
			nameSpan := p.internBytes(p.src[fs:fe], true)
			if p.fieldCount < MaxFields {
				p.fields[p.fieldCount] = Field{Name: nameSpan, Val: valSpan}
				p.fieldCount++
				fCnt++
			}
			if bytesEqualFoldASCII(p.spanBytes(nameSpan), "author") {
				authOff, authCnt = p.splitAuthors(valSpan)
			}
			p.skipWS()
			if p.pos < len(p.src) && p.src[p.pos] == ',' {
				p.pos++
			}
		}

		if p.entryCount < MaxEntries {
			p.entries[p.entryCount] = Entry{
				Kind:       kind,
				CiteKey:    citeKey,
				FieldStart: fStart,
				FieldCount: fCnt,
				AuthorOff:  authOff,
				AuthorCnt:  authCnt,
			}
			p.entryCount++
			parsed++
		}
	}
	return parsed
}

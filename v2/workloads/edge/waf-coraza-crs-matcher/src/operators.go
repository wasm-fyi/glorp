package main

import (
	"bytes"
	"unicode/utf8"
)

type OperatorKind uint8

const (
	OpRx OperatorKind = iota
	OpPm
	OpDetectSQLi
	OpDetectXSS
	OpContains
	OpBeginsWith
	OpEndsWith
	OpStreq
	OpWithin
	OpGe
	OpGt
	OpLt
	OpEq
	OpIpMatch
	OpValidateByteRange
	OpValidateUtf8
)

// ============================================================================
// 1. Thompson NFA Regex Engine (@rx) - Zero-alloc per match
// ============================================================================

type nfaOp uint8

const (
	nfaMatch nfaOp = iota
	nfaLiteral
	nfaAny
	nfaClass
	nfaSplit
	nfaJmp
	nfaAnchorStart
	nfaAnchorEnd
	nfaWordBound
)

type nfaInst struct {
	op    nfaOp
	ch    byte
	class uint16
	out1  int16
	out2  int16
}

type charClass struct {
	bits [4]uint64 // 256-bit ASCII bitmap
}

func (c *charClass) set(b byte) {
	c.bits[b>>6] |= 1 << (b & 63)
}

func (c *charClass) has(b byte) bool {
	return (c.bits[b>>6] & (1 << (b & 63))) != 0
}

func (c *charClass) invert() {
	for i := 0; i < 4; i++ {
		c.bits[i] = ^c.bits[i]
	}
}

type CompiledRegex struct {
	insts    []nfaInst
	classes  []charClass
	caseFold bool
	anchored bool
}

// RegexScratch holds reusable state vectors so NFA execution never allocates.
type RegexScratch struct {
	cur  [512]int16
	nxt  [512]int16
	mark [512]uint32
	gen  uint32
}

type rxParser struct {
	pat      string
	pos      int
	insts    []nfaInst
	classes  []charClass
	caseFold bool
}

type rxFrag struct {
	start int16
	end   int16 // points to trailing jump/placeholder; we compile using direct slices
}

func compileRegex(pattern string) CompiledRegex {
	p := &rxParser{pat: pattern}
	// Handle leading (?i)
	if len(p.pat) >= 4 && p.pat[:4] == "(?i)" {
		p.caseFold = true
		p.pos = 4
	}
	anchored := len(p.pat) > p.pos && p.pat[p.pos] == '^'
	_, ok := p.parseExpr()
	if !ok {
		p.insts = append(p.insts[:0], nfaInst{op: nfaMatch})
	} else {
		p.insts = append(p.insts, nfaInst{op: nfaMatch})
	}
	return CompiledRegex{
		insts:    p.insts,
		classes:  p.classes,
		caseFold: p.caseFold,
		anchored: anchored,
	}
}

func (p *rxParser) emit(ins nfaInst) int16 {
	idx := int16(len(p.insts))
	p.insts = append(p.insts, ins)
	return idx
}

func (p *rxParser) parseExpr() (int16, bool) {
	start, ok := p.parseConcat()
	if !ok {
		return -1, false
	}
	for p.pos < len(p.pat) && p.pat[p.pos] == '|' {
		p.pos++
		// Insert a split before the left branch by wrapping:
		// We rewrite via splice at `start` using a helper splice.
		leftStart := start
		leftEnd := int16(len(p.insts))
		jmpIdx := p.emit(nfaInst{op: nfaJmp, out1: -1})
		rightStart, ok2 := p.parseConcat()
		if !ok2 {
			return -1, false
		}
		afterRight := int16(len(p.insts))
		p.insts[jmpIdx].out1 = afterRight
		// We need entry to jump to split(leftStart, rightStart).
		// Shift left..afterRight by 1? Easier: emit split at leftStart by inserting 1 inst
		// and bumping all internal targets >= leftStart by +1!
		p.insertSplitAt(leftStart, leftStart+1, rightStart+1)
		_ = leftEnd
		start = leftStart
	}
	return start, true
}

func (p *rxParser) insertSplitAt(at int16, t1, t2 int16) {
	p.insts = append(p.insts, nfaInst{})
	copy(p.insts[at+1:], p.insts[at:len(p.insts)-1])
	for i := int(at) + 1; i < len(p.insts); i++ {
		ins := &p.insts[i]
		if ins.op == nfaSplit || ins.op == nfaJmp {
			if ins.out1 >= at {
				ins.out1++
			}
			if ins.op == nfaSplit && ins.out2 >= at {
				ins.out2++
			}
		}
	}
	p.insts[at] = nfaInst{op: nfaSplit, out1: t1, out2: t2}
}

func (p *rxParser) parseConcat() (int16, bool) {
	start := int16(len(p.insts))
	count := 0
	for p.pos < len(p.pat) {
		c := p.pat[p.pos]
		if c == ')' || c == '|' {
			break
		}
		if _, ok := p.parseQuantified(); !ok {
			return -1, false
		}
		count++
	}
	if count == 0 {
		// Empty branch: emit no-op jump to next instruction
		idx := p.emit(nfaInst{op: nfaJmp, out1: int16(len(p.insts) + 1)})
		return idx, true
	}
	return start, true
}

func (p *rxParser) parseQuantified() (int16, bool) {
	atomStart := int16(len(p.insts))
	if _, ok := p.parseAtom(); !ok {
		return -1, false
	}
	if p.pos < len(p.pat) {
		switch p.pat[p.pos] {
		case '*':
			p.pos++
			if p.pos < len(p.pat) && p.pat[p.pos] == '?' {
				p.pos++ // non-greedy (same match semantics for boolean matching)
			}
			afterBody := int16(len(p.insts))
			p.emit(nfaInst{op: nfaJmp, out1: atomStart})
			// Insert split at atomStart: body is atomStart+1, exit is len(p.insts)+1
			p.insertSplitAt(atomStart, atomStart+1, int16(len(p.insts)+1))
			// Fix back-edge jump which was bumped to atomStart+1 -> should jump to atomStart
			p.insts[afterBody+1].out1 = atomStart
		case '+':
			p.pos++
			if p.pos < len(p.pat) && p.pat[p.pos] == '?' {
				p.pos++
			}
			p.emit(nfaInst{op: nfaSplit, out1: atomStart, out2: int16(len(p.insts) + 1)})
		case '?':
			p.pos++
			if p.pos < len(p.pat) && p.pat[p.pos] == '?' {
				p.pos++
			}
			p.insertSplitAt(atomStart, atomStart+1, int16(len(p.insts)+1))
		case '{':
			minRep, maxRep, ok := p.parseBraces()
			if ok {
				bodyLen := int(len(p.insts)) - int(atomStart)
				bodyCopy := make([]nfaInst, bodyLen)
				copy(bodyCopy, p.insts[atomStart:])
				// Truncate back to atomStart and emit minRep required + optional/unbounded tail
				p.insts = p.insts[:atomStart]
				for r := 0; r < minRep; r++ {
					p.appendCloned(bodyCopy, atomStart)
				}
				if maxRep < 0 {
					// unbounded: append (body)*
					loopStart := int16(len(p.insts))
					p.appendCloned(bodyCopy, atomStart)
					afterBody := int16(len(p.insts))
					p.emit(nfaInst{op: nfaJmp, out1: loopStart})
					p.insertSplitAt(loopStart, loopStart+1, int16(len(p.insts)+1))
					p.insts[afterBody+1].out1 = loopStart
				} else {
					for r := minRep; r < maxRep; r++ {
						optStart := int16(len(p.insts))
						p.appendCloned(bodyCopy, atomStart)
						p.insertSplitAt(optStart, optStart+1, int16(len(p.insts)+1))
					}
				}
			}
		}
	}
	return atomStart, true
}

func (p *rxParser) appendCloned(body []nfaInst, origBase int16) {
	newBase := int16(len(p.insts))
	delta := newBase - origBase
	for _, ins := range body {
		c := ins
		if c.op == nfaSplit || c.op == nfaJmp {
			c.out1 += delta
			if c.op == nfaSplit {
				c.out2 += delta
			}
		}
		p.insts = append(p.insts, c)
	}
}

func (p *rxParser) parseBraces() (int, int, bool) {
	save := p.pos
	p.pos++ // skip '{'
	minRep := 0
	hasMin := false
	for p.pos < len(p.pat) && p.pat[p.pos] >= '0' && p.pat[p.pos] <= '9' {
		minRep = minRep*10 + int(p.pat[p.pos]-'0')
		p.pos++
		hasMin = true
	}
	if !hasMin {
		p.pos = save
		return 0, 0, false
	}
	maxRep := minRep
	if p.pos < len(p.pat) && p.pat[p.pos] == ',' {
		p.pos++
		if p.pos < len(p.pat) && p.pat[p.pos] == '}' {
			maxRep = -1
		} else {
			maxRep = 0
			for p.pos < len(p.pat) && p.pat[p.pos] >= '0' && p.pat[p.pos] <= '9' {
				maxRep = maxRep*10 + int(p.pat[p.pos]-'0')
				p.pos++
			}
		}
	}
	if p.pos >= len(p.pat) || p.pat[p.pos] != '}' {
		p.pos = save
		return 0, 0, false
	}
	p.pos++
	if minRep > 8 {
		minRep = 8
	}
	if maxRep > 12 {
		maxRep = 12
	}
	return minRep, maxRep, true
}

func (p *rxParser) addClass(cc charClass) uint16 {
	id := uint16(len(p.classes))
	p.classes = append(p.classes, cc)
	return id
}

func addBuiltinClass(cc *charClass, code byte) {
	switch code {
	case 'd':
		for c := byte('0'); c <= '9'; c++ {
			cc.set(c)
		}
	case 'D':
		var tmp charClass
		addBuiltinClass(&tmp, 'd')
		tmp.invert()
		for i := 0; i < 4; i++ {
			cc.bits[i] |= tmp.bits[i]
		}
	case 'w':
		for c := byte('0'); c <= '9'; c++ {
			cc.set(c)
		}
		for c := byte('a'); c <= 'z'; c++ {
			cc.set(c)
		}
		for c := byte('A'); c <= 'Z'; c++ {
			cc.set(c)
		}
		cc.set('_')
	case 'W':
		var tmp charClass
		addBuiltinClass(&tmp, 'w')
		tmp.invert()
		for i := 0; i < 4; i++ {
			cc.bits[i] |= tmp.bits[i]
		}
	case 's':
		cc.set(' ')
		cc.set('\t')
		cc.set('\n')
		cc.set('\r')
		cc.set('\f')
		cc.set('\v')
	case 'S':
		var tmp charClass
		addBuiltinClass(&tmp, 's')
		tmp.invert()
		for i := 0; i < 4; i++ {
			cc.bits[i] |= tmp.bits[i]
		}
	}
}

func (p *rxParser) parseAtom() (int16, bool) {
	if p.pos >= len(p.pat) {
		return -1, false
	}
	c := p.pat[p.pos]
	switch c {
	case '(':
		p.pos++
		// Non-capturing (?:...)
		if p.pos+1 < len(p.pat) && p.pat[p.pos] == '?' && p.pat[p.pos+1] == ':' {
			p.pos += 2
		}
		st, ok := p.parseExpr()
		if !ok {
			return -1, false
		}
		if p.pos < len(p.pat) && p.pat[p.pos] == ')' {
			p.pos++
		}
		return st, true
	case '[':
		return p.parseCharClass()
	case '.':
		p.pos++
		return p.emit(nfaInst{op: nfaAny}), true
	case '^':
		p.pos++
		return p.emit(nfaInst{op: nfaAnchorStart}), true
	case '$':
		p.pos++
		return p.emit(nfaInst{op: nfaAnchorEnd}), true
	case '\\':
		p.pos++
		if p.pos >= len(p.pat) {
			return -1, false
		}
		esc := p.pat[p.pos]
		p.pos++
		switch esc {
		case 'd', 'D', 'w', 'W', 's', 'S':
			var cc charClass
			addBuiltinClass(&cc, esc)
			return p.emit(nfaInst{op: nfaClass, class: p.addClass(cc)}), true
		case 'b':
			return p.emit(nfaInst{op: nfaWordBound}), true
		case 'n':
			return p.emit(nfaInst{op: nfaLiteral, ch: '\n'}), true
		case 'r':
			return p.emit(nfaInst{op: nfaLiteral, ch: '\r'}), true
		case 't':
			return p.emit(nfaInst{op: nfaLiteral, ch: '\t'}), true
		default:
			if p.caseFold && esc >= 'A' && esc <= 'Z' {
				esc += 32
			}
			return p.emit(nfaInst{op: nfaLiteral, ch: esc}), true
		}
	default:
		p.pos++
		if p.caseFold && c >= 'A' && c <= 'Z' {
			c += 32
		}
		return p.emit(nfaInst{op: nfaLiteral, ch: c}), true
	}
}

func (p *rxParser) parseCharClass() (int16, bool) {
	p.pos++ // skip '['
	neg := false
	if p.pos < len(p.pat) && p.pat[p.pos] == '^' {
		neg = true
		p.pos++
	}
	var cc charClass
	first := true
	for p.pos < len(p.pat) {
		c := p.pat[p.pos]
		if c == ']' && !first {
			p.pos++
			break
		}
		first = false
		if c == '\\' && p.pos+1 < len(p.pat) {
			p.pos++
			esc := p.pat[p.pos]
			p.pos++
			switch esc {
			case 'd', 'D', 'w', 'W', 's', 'S':
				addBuiltinClass(&cc, esc)
			case 'n':
				cc.set('\n')
			case 'r':
				cc.set('\r')
			case 't':
				cc.set('\t')
			default:
				cc.set(esc)
			}
			continue
		}
		// Check range a-z
		if p.pos+2 < len(p.pat) && p.pat[p.pos+1] == '-' && p.pat[p.pos+2] != ']' {
			lo := c
			hi := p.pat[p.pos+2]
			p.pos += 3
			for ch := lo; ch <= hi; ch++ {
				cc.set(ch)
				if p.caseFold {
					if ch >= 'A' && ch <= 'Z' {
						cc.set(ch + 32)
					} else if ch >= 'a' && ch <= 'z' {
						cc.set(ch - 32)
					}
				}
				if ch == 255 {
					break
				}
			}
			continue
		}
		cc.set(c)
		if p.caseFold {
			if c >= 'A' && c <= 'Z' {
				cc.set(c + 32)
			} else if c >= 'a' && c <= 'z' {
				cc.set(c - 32)
			}
		}
		p.pos++
	}
	if neg {
		cc.invert()
	}
	return p.emit(nfaInst{op: nfaClass, class: p.addClass(cc)}), true
}

func isWordChar(b byte) bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || (b >= '0' && b <= '9') || b == '_'
}

func (rx *CompiledRegex) addState(sc *RegexScratch, list *[512]int16, count *int, pc int16, input []byte, pos int) {
	if pc < 0 || int(pc) >= len(rx.insts) {
		return
	}
	if sc.mark[pc] == sc.gen {
		return
	}
	sc.mark[pc] = sc.gen
	ins := rx.insts[pc]
	switch ins.op {
	case nfaJmp:
		rx.addState(sc, list, count, ins.out1, input, pos)
	case nfaSplit:
		rx.addState(sc, list, count, ins.out1, input, pos)
		rx.addState(sc, list, count, ins.out2, input, pos)
	case nfaAnchorStart:
		if pos == 0 {
			rx.addState(sc, list, count, pc+1, input, pos)
		}
	case nfaAnchorEnd:
		if pos == len(input) {
			rx.addState(sc, list, count, pc+1, input, pos)
		}
	case nfaWordBound:
		prevW := pos > 0 && isWordChar(input[pos-1])
		currW := pos < len(input) && isWordChar(input[pos])
		if prevW != currW {
			rx.addState(sc, list, count, pc+1, input, pos)
		}
	default:
		if *count < 512 {
			list[*count] = pc
			*count++
		}
	}
}

// Match returns (matched, matchEndOffset).
func (rx *CompiledRegex) Match(input []byte, sc *RegexScratch) (bool, int) {
	if len(rx.insts) == 0 {
		return false, -1
	}
	n := len(input)
	curN := 0
	sc.gen++
	rx.addState(sc, &sc.cur, &curN, 0, input, 0)

	for pos := 0; pos <= n; pos++ {
		// Check for accepting state
		for i := 0; i < curN; i++ {
			if rx.insts[sc.cur[i]].op == nfaMatch {
				return true, pos
			}
		}
		if pos == n {
			break
		}
		ch := input[pos]
		cmpCh := ch
		if rx.caseFold && cmpCh >= 'A' && cmpCh <= 'Z' {
			cmpCh += 32
		}

		nxtN := 0
		sc.gen++
		for i := 0; i < curN; i++ {
			pc := sc.cur[i]
			ins := rx.insts[pc]
			switch ins.op {
			case nfaLiteral:
				if cmpCh == ins.ch {
					rx.addState(sc, &sc.nxt, &nxtN, pc+1, input, pos+1)
				}
			case nfaAny:
				if ch != '\n' {
					rx.addState(sc, &sc.nxt, &nxtN, pc+1, input, pos+1)
				}
			case nfaClass:
				if rx.classes[ins.class].has(ch) {
					rx.addState(sc, &sc.nxt, &nxtN, pc+1, input, pos+1)
				}
			}
		}
		if !rx.anchored {
			rx.addState(sc, &sc.nxt, &nxtN, 0, input, pos+1)
		}
		copy(sc.cur[:nxtN], sc.nxt[:nxtN])
		curN = nxtN
		if curN == 0 && rx.anchored {
			break
		}
	}
	return false, -1
}

// ============================================================================
// 2. Aho-Corasick Multi-Pattern Matcher (@pm / @pmFromFile)
// ============================================================================

type acNode struct {
	next [64]int16 // compact lowercase/symbol alphabet mapped via acCharMap
	fail int16
	out  int16 // pattern index + 1, 0 if none
}

var acCharMap [256]int8

func initACCharMap() {
	for i := range acCharMap {
		acCharMap[i] = -1
	}
	idx := int8(0)
	for c := 'a'; c <= 'z'; c++ {
		acCharMap[c] = idx
		acCharMap[c-32] = idx // case-insensitive folding
		idx++
	}
	for c := '0'; c <= '9'; c++ {
		acCharMap[c] = idx
		idx++
	}
	extra := " /._-:;<>()'\"\\$%{}[]|&*+=?#~`"
	for i := 0; i < len(extra) && idx < 64; i++ {
		acCharMap[extra[i]] = idx
		idx++
	}
}

type AhoCorasick struct {
	nodes    []acNode
	patterns []string
}

func buildAhoCorasick(patterns []string) AhoCorasick {
	ac := AhoCorasick{
		nodes:    make([]acNode, 1, 128),
		patterns: patterns,
	}
	for patIdx, pat := range patterns {
		cur := int16(0)
		for i := 0; i < len(pat); i++ {
			cid := acCharMap[pat[i]]
			if cid < 0 {
				cid = acCharMap[' ']
			}
			nxt := ac.nodes[cur].next[cid]
			if nxt == 0 {
				nxt = int16(len(ac.nodes))
				ac.nodes = append(ac.nodes, acNode{})
				ac.nodes[cur].next[cid] = nxt
			}
			cur = nxt
		}
		if ac.nodes[cur].out == 0 {
			ac.nodes[cur].out = int16(patIdx + 1)
		}
	}
	// BFS failure links
	queue := make([]int16, 0, len(ac.nodes))
	for c := 0; c < 64; c++ {
		nxt := ac.nodes[0].next[c]
		if nxt != 0 {
			ac.nodes[nxt].fail = 0
			queue = append(queue, nxt)
		}
	}
	for head := 0; head < len(queue); head++ {
		u := queue[head]
		f := ac.nodes[u].fail
		if ac.nodes[u].out == 0 && ac.nodes[f].out != 0 {
			ac.nodes[u].out = ac.nodes[f].out
		}
		for c := 0; c < 64; c++ {
			v := ac.nodes[u].next[c]
			if v != 0 {
				ac.nodes[v].fail = ac.nodes[f].next[c]
				queue = append(queue, v)
			} else {
				ac.nodes[u].next[c] = ac.nodes[f].next[c]
			}
		}
	}
	return ac
}

// Match returns (matched, patternIndex, offset).
func (ac *AhoCorasick) Match(input []byte) (bool, int, int) {
	if len(ac.nodes) == 0 {
		return false, -1, -1
	}
	state := int16(0)
	for i, b := range input {
		cid := acCharMap[b]
		if cid < 0 {
			state = 0
			continue
		}
		state = ac.nodes[state].next[cid]
		if out := ac.nodes[state].out; out != 0 {
			return true, int(out - 1), i
		}
	}
	return false, -1, -1
}

// ============================================================================
// 3. Libinjection-style SQLi Fingerprint Detector (@detectSQLi)
// ============================================================================

const (
	sqliTokNone byte = 0
	sqliTokStr  byte = 's' // string literal
	sqliTokNum  byte = '1' // number
	sqliTokOp   byte = 'o' // operator (=, <, >, +, -, ||)
	sqliTokAnd  byte = '&' // logical AND/OR/XOR
	sqliTokUn   byte = 'U' // UNION / INTERSECT / EXCEPT
	sqliTokKw   byte = 'k' // SQL keyword (SELECT, FROM, WHERE, DROP, EXEC, SLEEP, BENCHMARK)
	sqliTokFunc byte = 'f' // SQL function (CHAR, CONCAT, SUBSTRING, WAITFOR, LOAD_FILE)
	sqliTokLP   byte = '('
	sqliTokRP   byte = ')'
	sqliTokSemi byte = ';'
	sqliTokCom  byte = 'c' // comment (--, #, /* */)
	sqliTokVar  byte = 'v' // identifier / column / @@version
)

var sqliKeywords = [...]string{
	"select", "from", "where", "insert", "update", "delete", "drop",
	"alter", "create", "table", "into", "values", "having", "group",
	"order", "limit", "offset", "exec", "execute", "declare", "cast",
	"convert", "waitfor", "delay", "shutdown", "xp_cmdshell", "information_schema",
	"sysobjects", "pg_sleep", "dbms_pipe", "extractvalue", "updatexml",
}

var sqliFuncs = [...]string{
	"sleep", "benchmark", "concat", "group_concat", "char", "chr",
	"substring", "substr", "ascii", "hex", "unhex", "load_file",
	"version", "database", "user", "current_user", "if", "elt", "coalesce",
}

var sqliBadFingerprints = [...]string{
	"s&1o1", "1&1o1", "s&so", "1&so", "sUs", "1Uk", "sUk", "Ukf",
	"Uk(", "k&1o1", "s;k", "1;k", "v;k", "s)Uk", "1)Uk", "s&f(",
	"1&f(", "s;f(", "1;f(", "k*k", "Uk*", "s&1c", "1&1c", "so1c",
	"sos", "1o1c", "s)c", "kf(", "vkf(", "sUk*", "1Uk*", "s)ok",
	"s&vov", "1&vov", "s&1", "s;v", "vokf", "f(1)",
}

func foldLowerEq(b []byte, kw string) bool {
	if len(b) != len(kw) {
		return false
	}
	for i := 0; i < len(kw); i++ {
		c := b[i]
		if c >= 'A' && c <= 'Z' {
			c += 32
		}
		if c != kw[i] {
			return false
		}
	}
	return true
}

func detectSQLi(input []byte) (bool, uint32) {
	if len(input) < 3 {
		return false, 0
	}
	var fp [16]byte
	fpLen := 0
	kwScore := uint32(0)
	n := len(input)

	pushTok := func(t byte) {
		if fpLen < len(fp) {
			// Fold repeated identical non-paren tokens
			if fpLen > 0 && fp[fpLen-1] == t && t != '(' && t != ')' {
				return
			}
			fp[fpLen] = t
			fpLen++
		}
	}

	for i := 0; i < n && fpLen < len(fp); {
		b := input[i]
		if isAsciiSpace(b) {
			i++
			continue
		}
		// Comments
		if (b == '-' && i+1 < n && input[i+1] == '-') || b == '#' {
			pushTok(sqliTokCom)
			kwScore += 2
			break
		}
		if b == '/' && i+1 < n && input[i+1] == '*' {
			pushTok(sqliTokCom)
			kwScore += 2
			i += 2
			for i+1 < n && !(input[i] == '*' && input[i+1] == '/') {
				i++
			}
			if i+1 < n {
				i += 2
			}
			continue
		}
		// String literal
		if b == '\'' || b == '"' || b == '`' {
			quote := b
			i++
			for i < n && input[i] != quote {
				if input[i] == '\\' && i+1 < n {
					i++
				}
				i++
			}
			if i < n {
				i++
			}
			pushTok(sqliTokStr)
			continue
		}
		// Number
		if b >= '0' && b <= '9' {
			for i < n && ((input[i] >= '0' && input[i] <= '9') || input[i] == '.' || input[i] == 'x' || input[i] == 'X') {
				i++
			}
			pushTok(sqliTokNum)
			continue
		}
		// Operators
		if b == '=' || b == '<' || b == '>' || b == '!' || b == '+' || b == '-' || b == '*' || b == '/' {
			if b == '*' {
				pushTok('*')
			} else {
				pushTok(sqliTokOp)
			}
			i++
			for i < n && (input[i] == '=' || input[i] == '>' || input[i] == '<') {
				i++
			}
			continue
		}
		if b == '|' && i+1 < n && input[i+1] == '|' {
			pushTok(sqliTokAnd)
			kwScore += 2
			i += 2
			continue
		}
		if b == '&' && i+1 < n && input[i+1] == '&' {
			pushTok(sqliTokAnd)
			kwScore += 2
			i += 2
			continue
		}
		if b == '(' {
			pushTok(sqliTokLP)
			i++
			continue
		}
		if b == ')' {
			pushTok(sqliTokRP)
			i++
			continue
		}
		if b == ';' {
			pushTok(sqliTokSemi)
			kwScore += 2
			i++
			continue
		}
		// Identifiers / keywords
		if (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || b == '_' || b == '@' {
			start := i
			i++
			for i < n && (isWordChar(input[i]) || input[i] == '@') {
				i++
			}
			word := input[start:i]
			if foldLowerEq(word, "or") || foldLowerEq(word, "and") || foldLowerEq(word, "xor") {
				pushTok(sqliTokAnd)
				kwScore += 2
			} else if foldLowerEq(word, "union") || foldLowerEq(word, "intersect") || foldLowerEq(word, "except") {
				pushTok(sqliTokUn)
				kwScore += 4
			} else if foldLowerEq(word, "all") || foldLowerEq(word, "distinct") {
				// modifier after UNION
				kwScore++
			} else {
				classified := false
				for _, kw := range sqliKeywords {
					if foldLowerEq(word, kw) {
						pushTok(sqliTokKw)
						kwScore += 3
						classified = true
						break
					}
				}
				if !classified {
					for _, fn := range sqliFuncs {
						if foldLowerEq(word, fn) {
							pushTok(sqliTokFunc)
							kwScore += 4
							classified = true
							break
						}
					}
				}
				if !classified {
					if len(word) >= 2 && word[0] == '@' && word[1] == '@' {
						kwScore += 4
					}
					pushTok(sqliTokVar)
				}
			}
			continue
		}
		i++
	}

	fpSlice := fp[:fpLen]
	for idx, bad := range sqliBadFingerprints {
		if bytes.Contains(fpSlice, []byte(bad)) {
			return true, (uint32(idx+1) << 8) | kwScore
		}
	}
	// Secondary structural heuristic: high SQL keyword density + comment or semicolon
	if kwScore >= 9 && (bytes.IndexByte(fpSlice, sqliTokCom) >= 0 || bytes.IndexByte(fpSlice, sqliTokSemi) >= 0 || bytes.IndexByte(fpSlice, sqliTokUn) >= 0) {
		return true, 0xF000 | kwScore
	}
	return false, kwScore
}

// ============================================================================
// 4. Libinjection-style XSS HTML/JS Lexical Detector (@detectXSS)
// ============================================================================

var xssDangerousTags = [...]string{
	"script", "iframe", "object", "embed", "svg", "math", "applet",
	"meta", "link", "style", "base", "form", "body", "img", "video",
	"audio", "details", "marquee", "input", "textarea", "button",
}

var xssEventPrefixes = [...]string{
	"onload", "onerror", "onclick", "onmouseover", "onfocus", "onblur",
	"onsubmit", "oninput", "onchange", "ontoggle", "onanimationstart",
	"onpointerenter", "onauxclick", "onbeforeinput",
}

var xssDangerousSchemes = [...]string{
	"javascript:", "vbscript:", "data:text/html", "livescript:", "expression(",
}

func detectXSS(input []byte) (bool, uint32) {
	if len(input) < 4 {
		return false, 0
	}
	n := len(input)
	score := uint32(0)

	// Fast scheme / expression scan
	var lowerBuf [512]byte
	ln := n
	if ln > len(lowerBuf) {
		ln = len(lowerBuf)
	}
	for i := 0; i < ln; i++ {
		c := input[i]
		if c >= 'A' && c <= 'Z' {
			c += 32
		}
		lowerBuf[i] = c
	}
	low := lowerBuf[:ln]
	for idx, sch := range xssDangerousSchemes {
		if bytes.Contains(low, []byte(sch)) {
			return true, uint32(0x100 + idx)
		}
	}

	// HTML tag & attribute scanner
	for i := 0; i < n; i++ {
		if input[i] == '<' && i+1 < n {
			j := i + 1
			if input[j] == '/' {
				j++
			}
			tStart := j
			for j < n && ((input[j] >= 'a' && input[j] <= 'z') || (input[j] >= 'A' && input[j] <= 'Z') || (input[j] >= '0' && input[j] <= '9')) {
				j++
			}
			tag := input[tStart:j]
			if len(tag) > 0 {
				isDangerous := false
				for _, dt := range xssDangerousTags {
					if foldLowerEq(tag, dt) {
						isDangerous = true
						break
					}
				}
				if isDangerous {
					if foldLowerEq(tag, "script") || foldLowerEq(tag, "iframe") || foldLowerEq(tag, "svg") || foldLowerEq(tag, "object") {
						return true, 0x201
					}
					score += 3
				}
				// Scan attributes until '>'
				for j < n && input[j] != '>' {
					for j < n && (isAsciiSpace(input[j]) || input[j] == '/' || input[j] == '"' || input[j] == '\'') {
						j++
					}
					aStart := j
					for j < n && (isWordChar(input[j]) || input[j] == '-') {
						j++
					}
					attr := input[aStart:j]
					if len(attr) >= 5 {
						for _, ev := range xssEventPrefixes {
							if foldLowerEq(attr, ev) {
								// Confirm '=' follows
								k := j
								for k < n && isAsciiSpace(input[k]) {
									k++
								}
								if k < n && input[k] == '=' {
									return true, 0x301
								}
							}
						}
					}
					if foldLowerEq(attr, "srcdoc") || foldLowerEq(attr, "xlink:href") || foldLowerEq(attr, "formaction") {
						score += 4
					}
					if j < n && input[j] != '>' {
						j++
					}
				}
			}
		}
		// Attribute breakout pattern outside tags: " onmouseover= or ' autofocus onfocus=
		if (input[i] == '"' || input[i] == '\'') && i+6 < n {
			j := i + 1
			for j < n && isAsciiSpace(input[j]) {
				j++
			}
			aStart := j
			for j < n && isWordChar(input[j]) {
				j++
			}
			if j > aStart+3 {
				attr := input[aStart:j]
				for _, ev := range xssEventPrefixes {
					if foldLowerEq(attr, ev) {
						return true, 0x401
					}
				}
			}
		}
	}
	return score >= 6, score
}

// ============================================================================
// 5. IPv4 CIDR Matcher (@ipMatch) & Byte/UTF-8 Validators
// ============================================================================

type CIDRRange struct {
	net  uint32
	mask uint32
}

func parseIPv4(b []byte) (uint32, bool) {
	var ip uint32
	var octet uint32
	dots := 0
	digits := 0
	for _, c := range b {
		if c >= '0' && c <= '9' {
			octet = octet*10 + uint32(c-'0')
			digits++
			if octet > 255 || digits > 3 {
				return 0, false
			}
		} else if c == '.' {
			if digits == 0 || dots >= 3 {
				return 0, false
			}
			ip = (ip << 8) | octet
			octet = 0
			digits = 0
			dots++
		} else {
			return 0, false
		}
	}
	if dots != 3 || digits == 0 {
		return 0, false
	}
	return (ip << 8) | octet, true
}

func matchCIDRs(ipBytes []byte, cidrs []CIDRRange) bool {
	ip, ok := parseIPv4(ipBytes)
	if !ok {
		return false
	}
	for _, r := range cidrs {
		if (ip & r.mask) == r.net {
			return true
		}
	}
	return false
}

func validateByteRange(data []byte, lo, hi byte) bool {
	// Returns true when an OUT-OF-RANGE byte is detected (ModSecurity @validateByteRange semantics)
	for _, b := range data {
		if b < lo || b > hi {
			return true
		}
	}
	return false
}

func validateUtf8Invalid(data []byte) bool {
	// Returns true when invalid UTF-8 is detected (ModSecurity @validateUtf8Encoding semantics)
	return !utf8.Valid(data)
}

func parseInt64Ascii(b []byte) (int64, bool) {
	if len(b) == 0 {
		return 0, false
	}
	neg := false
	i := 0
	if b[0] == '-' {
		neg = true
		i = 1
	} else if b[0] == '+' {
		i = 1
	}
	if i >= len(b) {
		return 0, false
	}
	var val int64
	for ; i < len(b); i++ {
		if b[i] < '0' || b[i] > '9' {
			return 0, false
		}
		val = val*10 + int64(b[i]-'0')
	}
	if neg {
		val = -val
	}
	return val, true
}

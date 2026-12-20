package main

const (
	symCap      = 256
	maxLines    = 512
	maxCodeSize = 4096
)

type SymEntry struct {
	Key  string
	Addr uint32
	Used bool
}

type SymTable struct {
	Entries [symCap]SymEntry
}

func (st *SymTable) Reset() {
	for i := 0; i < symCap; i++ {
		st.Entries[i].Used = false
		st.Entries[i].Key = ""
		st.Entries[i].Addr = 0
	}
}

func hashStr(s string) uint32 {
	var h uint32 = 2166136261
	for i := 0; i < len(s); i++ {
		h ^= uint32(s[i])
		h *= 16777619
	}
	return h
}

func (st *SymTable) Insert(key string, addr uint32) bool {
	idx := hashStr(key) & (symCap - 1)
	for i := 0; i < symCap; i++ {
		slot := (idx + uint32(i)) & (symCap - 1)
		if !st.Entries[slot].Used || st.Entries[slot].Key == key {
			st.Entries[slot] = SymEntry{Key: key, Addr: addr, Used: true}
			return true
		}
	}
	return false
}

func (st *SymTable) Lookup(key string) (uint32, bool) {
	idx := hashStr(key) & (symCap - 1)
	for i := 0; i < symCap; i++ {
		slot := (idx + uint32(i)) & (symCap - 1)
		if !st.Entries[slot].Used {
			return 0, false
		}
		if st.Entries[slot].Key == key {
			return st.Entries[slot].Addr, true
		}
	}
	return 0, false
}

type ParsedLine struct {
	Op      string
	Args    [4]string
	NumArgs int
	PC      uint32
	IsData  bool
}

type Assembler struct {
	Syms    SymTable
	Lines   [maxLines]ParsedLine
	NumLine int
	Out     [maxCodeSize]byte
	OutLen  int
	Errors  int
}

func trimSpace(s string) string {
	start := 0
	for start < len(s) && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r') {
		start++
	}
	end := len(s)
	for end > start && (s[end-1] == ' ' || s[end-1] == '\t' || s[end-1] == '\r') {
		end--
	}
	return s[start:end]
}

func stripComment(s string) string {
	for i := 0; i < len(s); i++ {
		if s[i] == '#' || (s[i] == '/' && i+1 < len(s) && s[i+1] == '/') {
			return s[:i]
		}
	}
	return s
}

func parseInt32(s string) (int32, bool) {
	s = trimSpace(s)
	if len(s) == 0 {
		return 0, false
	}
	neg := false
	idx := 0
	if s[0] == '-' {
		neg = true
		idx = 1
	} else if s[0] == '+' {
		idx = 1
	}
	if idx >= len(s) {
		return 0, false
	}
	var val uint64
	if idx+2 <= len(s) && s[idx] == '0' && (s[idx+1] == 'x' || s[idx+1] == 'X') {
		idx += 2
		if idx >= len(s) {
			return 0, false
		}
		for idx < len(s) {
			c := s[idx]
			var d uint64
			if c >= '0' && c <= '9' {
				d = uint64(c - '0')
			} else if c >= 'a' && c <= 'f' {
				d = uint64(c-'a') + 10
			} else if c >= 'A' && c <= 'F' {
				d = uint64(c-'A') + 10
			} else {
				return 0, false
			}
			val = (val << 4) | d
			idx++
		}
	} else {
		for idx < len(s) {
			c := s[idx]
			if c < '0' || c > '9' {
				return 0, false
			}
			val = val*10 + uint64(c-'0')
			idx++
		}
	}
	if neg {
		return -int32(val), true
	}
	return int32(val), true
}

func splitMemOperand(s string) (string, string, bool) {
	lp := -1
	rp := -1
	for i := 0; i < len(s); i++ {
		if s[i] == '(' {
			lp = i
		} else if s[i] == ')' {
			rp = i
		}
	}
	if lp < 0 || rp <= lp {
		return "", "", false
	}
	off := trimSpace(s[:lp])
	if off == "" {
		off = "0"
	}
	base := trimSpace(s[lp+1 : rp])
	return off, base, true
}

func (a *Assembler) resolveImmOrSym(expr string, pc uint32, isRel bool) (int32, bool) {
	expr = trimSpace(expr)
	if len(expr) > 5 && expr[:4] == "%hi(" && expr[len(expr)-1] == ')' {
		sym := expr[4 : len(expr)-1]
		if addr, ok := a.Syms.Lookup(sym); ok {
			hi, _ := splitHiLo(addr)
			return int32(hi), true
		}
		return 0, false
	}
	if len(expr) > 5 && expr[:4] == "%lo(" && expr[len(expr)-1] == ')' {
		sym := expr[4 : len(expr)-1]
		if addr, ok := a.Syms.Lookup(sym); ok {
			_, lo := splitHiLo(addr)
			return lo, true
		}
		return 0, false
	}
	if v, ok := parseInt32(expr); ok {
		return v, true
	}
	if addr, ok := a.Syms.Lookup(expr); ok {
		if isRel {
			return int32(addr) - int32(pc), true
		}
		return int32(addr), true
	}
	return 0, false
}

func (a *Assembler) emitWord(w uint32) {
	if a.OutLen+4 > maxCodeSize {
		a.Errors++
		return
	}
	a.Out[a.OutLen+0] = byte(w)
	a.Out[a.OutLen+1] = byte(w >> 8)
	a.Out[a.OutLen+2] = byte(w >> 16)
	a.Out[a.OutLen+3] = byte(w >> 24)
	a.OutLen += 4
}

func (a *Assembler) insnByteSize(op string, args [4]string, nargs int) uint32 {
	switch op {
	case ".text", ".data":
		return 0
	case ".equ":
		return 0
	case ".word":
		return uint32(nargs * 4)
	case "li":
		if v, ok := a.resolveImmOrSym(args[1], 0, false); ok {
			if v >= -2048 && v <= 2047 {
				return 4
			}
		}
		return 8
	case "la", "call", "tail":
		return 8
	default:
		return 4
	}
}

func (a *Assembler) Assemble(src string, baseAddr uint32) bool {
	a.Syms.Reset()
	a.NumLine = 0
	a.OutLen = 0
	a.Errors = 0

	textPC := baseAddr
	dataPC := baseAddr + 0x1000
	inData := false

	// Pass 1: tokenize lines, compute section PCs, and register labels/.equ in symbol table
	pos := 0
	for pos < len(src) {
		eol := pos
		for eol < len(src) && src[eol] != '\n' {
			eol++
		}
		line := trimSpace(stripComment(src[pos:eol]))
		pos = eol + 1
		if line == "" {
			continue
		}

		// Handle one or more labels on a line
		for {
			colon := -1
			for i := 0; i < len(line); i++ {
				if line[i] == ':' {
					colon = i
					break
				}
				if line[i] == ' ' || line[i] == '\t' {
					break
				}
			}
			if colon > 0 {
				lbl := line[:colon]
				curPC := textPC
				if inData {
					curPC = dataPC
				}
				a.Syms.Insert(lbl, curPC)
				line = trimSpace(line[colon+1:])
				if line == "" {
					break
				}
			} else {
				break
			}
		}
		if line == "" {
			continue
		}

		// Split mnemonic and comma-separated arguments
		sp := 0
		for sp < len(line) && line[sp] != ' ' && line[sp] != '\t' {
			sp++
		}
		op := line[:sp]
		rest := trimSpace(line[sp:])

		var pl ParsedLine
		pl.Op = op
		pl.IsData = inData
		if rest != "" {
			start := 0
			for i := 0; i <= len(rest); i++ {
				if i == len(rest) || rest[i] == ',' {
					if pl.NumArgs < 4 {
						pl.Args[pl.NumArgs] = trimSpace(rest[start:i])
						pl.NumArgs++
					}
					start = i + 1
				}
			}
		}

		if op == ".text" {
			inData = false
			continue
		}
		if op == ".data" {
			inData = true
			continue
		}
		if op == ".equ" && pl.NumArgs == 2 {
			if val, ok := parseInt32(pl.Args[1]); ok {
				a.Syms.Insert(pl.Args[0], uint32(val))
			} else {
				a.Errors++
			}
			continue
		}

		if inData {
			pl.PC = dataPC
			dataPC += a.insnByteSize(op, pl.Args, pl.NumArgs)
		} else {
			pl.PC = textPC
			textPC += a.insnByteSize(op, pl.Args, pl.NumArgs)
		}

		if a.NumLine < maxLines {
			a.Lines[a.NumLine] = pl
			a.NumLine++
		} else {
			a.Errors++
		}
	}

	// Pass 2: resolve symbols, expand pseudo-ops, and emit 32-bit little-endian words
	for i := 0; i < a.NumLine; i++ {
		pl := a.Lines[i]
		if pl.Op == ".word" {
			for k := 0; k < pl.NumArgs; k++ {
				v, ok := a.resolveImmOrSym(pl.Args[k], pl.PC+uint32(k*4), false)
				if !ok {
					a.Errors++
				}
				a.emitWord(uint32(v))
			}
			continue
		}
		if pl.IsData {
			continue
		}

		if a.emitPseudo(pl) {
			continue
		}

		spec, ok := lookupInsn(pl.Op)
		if !ok {
			a.Errors++
			continue
		}

		switch spec.Fmt {
		case FmtR:
			rd, ok1 := parseReg(pl.Args[0])
			rs1, ok2 := parseReg(pl.Args[1])
			rs2, ok3 := parseReg(pl.Args[2])
			if !ok1 || !ok2 || !ok3 {
				a.Errors++
				continue
			}
			a.emitWord(encodeR(spec.Opcode, rd, spec.Funct3, rs1, rs2, spec.Funct7))
		case FmtI:
			rd, ok1 := parseReg(pl.Args[0])
			rs1, ok2 := parseReg(pl.Args[1])
			imm, ok3 := a.resolveImmOrSym(pl.Args[2], pl.PC, false)
			if !ok1 || !ok2 || !ok3 {
				a.Errors++
				continue
			}
			a.emitWord(encodeI(spec.Opcode, rd, spec.Funct3, rs1, imm))
		case FmtIShift:
			rd, ok1 := parseReg(pl.Args[0])
			rs1, ok2 := parseReg(pl.Args[1])
			sh, ok3 := a.resolveImmOrSym(pl.Args[2], pl.PC, false)
			if !ok1 || !ok2 || !ok3 {
				a.Errors++
				continue
			}
			imm := (int32(spec.Funct7) << 5) | (sh & 31)
			a.emitWord(encodeI(spec.Opcode, rd, spec.Funct3, rs1, imm))
		case FmtILoad:
			rd, ok1 := parseReg(pl.Args[0])
			offStr, baseStr, okM := splitMemOperand(pl.Args[1])
			if okM {
				rs1, ok2 := parseReg(baseStr)
				imm, ok3 := a.resolveImmOrSym(offStr, pl.PC, false)
				if !ok1 || !ok2 || !ok3 {
					a.Errors++
					continue
				}
				a.emitWord(encodeI(spec.Opcode, rd, spec.Funct3, rs1, imm))
			} else if spec.Opcode == 0x67 && pl.NumArgs == 3 {
				rs1, ok2 := parseReg(pl.Args[1])
				imm, ok3 := a.resolveImmOrSym(pl.Args[2], pl.PC, false)
				if !ok1 || !ok2 || !ok3 {
					a.Errors++
					continue
				}
				a.emitWord(encodeI(spec.Opcode, rd, spec.Funct3, rs1, imm))
			} else {
				a.Errors++
			}
		case FmtS:
			rs2, ok1 := parseReg(pl.Args[0])
			offStr, baseStr, okM := splitMemOperand(pl.Args[1])
			rs1, ok2 := parseReg(baseStr)
			imm, ok3 := a.resolveImmOrSym(offStr, pl.PC, false)
			if !ok1 || !okM || !ok2 || !ok3 {
				a.Errors++
				continue
			}
			a.emitWord(encodeS(spec.Opcode, spec.Funct3, rs1, rs2, imm))
		case FmtB:
			rs1, ok1 := parseReg(pl.Args[0])
			rs2, ok2 := parseReg(pl.Args[1])
			off, ok3 := a.resolveImmOrSym(pl.Args[2], pl.PC, true)
			if !ok1 || !ok2 || !ok3 || (off&1) != 0 {
				a.Errors++
				continue
			}
			a.emitWord(encodeB(spec.Opcode, spec.Funct3, rs1, rs2, off))
		case FmtU:
			rd, ok1 := parseReg(pl.Args[0])
			imm20, ok2 := a.resolveImmOrSym(pl.Args[1], pl.PC, false)
			if !ok1 || !ok2 {
				a.Errors++
				continue
			}
			a.emitWord(encodeU(spec.Opcode, rd, uint32(imm20)))
		case FmtJ:
			rd, ok1 := parseReg(pl.Args[0])
			off, ok2 := a.resolveImmOrSym(pl.Args[1], pl.PC, true)
			if !ok1 || !ok2 || (off&1) != 0 {
				a.Errors++
				continue
			}
			a.emitWord(encodeJ(spec.Opcode, rd, off))
		}
	}

	return a.Errors == 0
}

func (a *Assembler) emitPseudo(pl ParsedLine) bool {
	switch pl.Op {
	case "nop":
		a.emitWord(encodeI(0x13, 0, 0, 0, 0))
		return true
	case "ret":
		a.emitWord(encodeI(0x67, 0, 0, 1, 0))
		return true
	case "mv":
		rd, ok1 := parseReg(pl.Args[0])
		rs, ok2 := parseReg(pl.Args[1])
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		a.emitWord(encodeI(0x13, rd, 0, rs, 0))
		return true
	case "not":
		rd, ok1 := parseReg(pl.Args[0])
		rs, ok2 := parseReg(pl.Args[1])
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		a.emitWord(encodeI(0x13, rd, 4, rs, -1))
		return true
	case "neg":
		rd, ok1 := parseReg(pl.Args[0])
		rs, ok2 := parseReg(pl.Args[1])
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		a.emitWord(encodeR(0x33, rd, 0, 0, rs, 0x20))
		return true
	case "seqz":
		rd, ok1 := parseReg(pl.Args[0])
		rs, ok2 := parseReg(pl.Args[1])
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		a.emitWord(encodeI(0x13, rd, 3, rs, 1))
		return true
	case "snez":
		rd, ok1 := parseReg(pl.Args[0])
		rs, ok2 := parseReg(pl.Args[1])
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		a.emitWord(encodeR(0x33, rd, 3, 0, rs, 0))
		return true
	case "j":
		off, ok := a.resolveImmOrSym(pl.Args[0], pl.PC, true)
		if !ok {
			a.Errors++
			return true
		}
		a.emitWord(encodeJ(0x6f, 0, off))
		return true
	case "jr":
		rs, ok := parseReg(pl.Args[0])
		if !ok {
			a.Errors++
			return true
		}
		a.emitWord(encodeI(0x67, 0, 0, rs, 0))
		return true
	case "li":
		rd, ok1 := parseReg(pl.Args[0])
		imm, ok2 := a.resolveImmOrSym(pl.Args[1], pl.PC, false)
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		if imm >= -2048 && imm <= 2047 {
			a.emitWord(encodeI(0x13, rd, 0, 0, imm))
		} else {
			hi, lo := splitHiLo(uint32(imm))
			a.emitWord(encodeU(0x37, rd, hi))
			a.emitWord(encodeI(0x13, rd, 0, rd, lo))
		}
		return true
	case "la":
		rd, ok1 := parseReg(pl.Args[0])
		addr, ok2 := a.Syms.Lookup(pl.Args[1])
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		rel := addr - pl.PC
		hi, lo := splitHiLo(rel)
		a.emitWord(encodeU(0x17, rd, hi))
		a.emitWord(encodeI(0x13, rd, 0, rd, lo))
		return true
	case "call", "tail":
		addr, ok := a.Syms.Lookup(pl.Args[0])
		if !ok {
			a.Errors++
			return true
		}
		rel := addr - pl.PC
		hi, lo := splitHiLo(rel)
		reg := uint32(1)
		if pl.Op == "tail" {
			reg = 6 // t1
		}
		a.emitWord(encodeU(0x17, reg, hi))
		if pl.Op == "call" {
			a.emitWord(encodeI(0x67, 1, 0, reg, lo))
		} else {
			a.emitWord(encodeI(0x67, 0, 0, reg, lo))
		}
		return true
	case "beqz", "bnez", "blez", "bgez", "bltz", "bgtz":
		rs, ok1 := parseReg(pl.Args[0])
		off, ok2 := a.resolveImmOrSym(pl.Args[1], pl.PC, true)
		if !ok1 || !ok2 {
			a.Errors++
			return true
		}
		switch pl.Op {
		case "beqz":
			a.emitWord(encodeB(0x63, 0, rs, 0, off))
		case "bnez":
			a.emitWord(encodeB(0x63, 1, rs, 0, off))
		case "blez":
			a.emitWord(encodeB(0x63, 5, 0, rs, off))
		case "bgez":
			a.emitWord(encodeB(0x63, 5, rs, 0, off))
		case "bltz":
			a.emitWord(encodeB(0x63, 4, rs, 0, off))
		case "bgtz":
			a.emitWord(encodeB(0x63, 4, 0, rs, off))
		}
		return true
	case "bgt", "ble", "bgtu", "bleu":
		rs1, ok1 := parseReg(pl.Args[0])
		rs2, ok2 := parseReg(pl.Args[1])
		off, ok3 := a.resolveImmOrSym(pl.Args[2], pl.PC, true)
		if !ok1 || !ok2 || !ok3 {
			a.Errors++
			return true
		}
		switch pl.Op {
		case "bgt":
			a.emitWord(encodeB(0x63, 4, rs2, rs1, off))
		case "ble":
			a.emitWord(encodeB(0x63, 5, rs2, rs1, off))
		case "bgtu":
			a.emitWord(encodeB(0x63, 6, rs2, rs1, off))
		case "bleu":
			a.emitWord(encodeB(0x63, 7, rs2, rs1, off))
		}
		return true
	}
	return false
}

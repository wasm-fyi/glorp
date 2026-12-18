package main

import (
	"math"
	"strconv"
	"strings"
)

type ValKind uint8

const (
	ValInt ValKind = iota
	ValReal
	ValBool
	ValName
	ValProc
	ValDict
	ValMark
)

type Value struct {
	kind  ValKind
	iVal  int64
	fVal  float64
	bVal  bool
	sVal  string
	start int32 // slice range [start, end) in gVM.tokens
	end   int32
	dict  int16
}

type TokenKind uint8

const (
	TokInt TokenKind = iota
	TokReal
	TokLitName
	TokExecName
	TokProc
	TokLBracket
	TokRBracket
)

type Token struct {
	kind  TokenKind
	iVal  int64
	fVal  float64
	sVal  string
	start int32 // slice range in gVM.tokens for TokProc
	end   int32
}

const (
	maxTokens      = 1024
	maxOpStack     = 256
	maxDicts       = 16
	maxDictEntries = 64
	maxGStack      = 32
	maxPathSegs    = 2048
	maxParseDepth  = 16
)

type DictEntry struct {
	key string
	val Value
}

type Dict struct {
	entries [maxDictEntries]DictEntry
	count   int
}

type PSVM struct {
	tokens    [maxTokens]Token
	tokCount  int32
	opStack   [maxOpStack]Value
	sp        int
	dicts     [maxDicts]Dict
	numDicts  int
	dictStack [maxDicts]int
	dsp       int
	gstack    [maxGStack]GState
	gsp       int
	gs        GState
	path      [maxPathSegs]PathSeg
	pathLen   int
	exitDepth int
	steps     int
}

var gVM PSVM

func (vm *PSVM) reset() {
	vm.tokCount = 0
	vm.sp = 0
	vm.numDicts = 2
	vm.dicts[0].count = 0
	vm.dicts[1].count = 0
	vm.dictStack[0] = 0
	vm.dictStack[1] = 1
	vm.dsp = 2
	vm.gsp = 0
	vm.gs = GState{ctm: identMatrix()}
	vm.pathLen = 0
	vm.exitDepth = 0
	vm.steps = 0
}

func (vm *PSVM) parseTokens(src string) (int32, int32, bool) {
	// Two-pass or stack-based into contiguous slices using temporary per-depth staging
	var frameBuf [maxParseDepth][256]Token
	var frameLen [maxParseDepth]int
	depth := 0
	n := len(src)
	i := 0

	emit := func(tok Token) bool {
		if frameLen[depth] >= 256 {
			return false
		}
		frameBuf[depth][frameLen[depth]] = tok
		frameLen[depth]++
		return true
	}

	for i < n {
		c := src[i]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
			i++
			continue
		}
		if c == '%' {
			for i < n && src[i] != '\n' {
				i++
			}
			continue
		}
		if c == '{' {
			if depth+1 >= maxParseDepth {
				return 0, 0, false
			}
			depth++
			frameLen[depth] = 0
			i++
			continue
		}
		if c == '}' {
			if depth == 0 {
				return 0, 0, false
			}
			cnt := frameLen[depth]
			if int(vm.tokCount)+cnt > maxTokens {
				return 0, 0, false
			}
			s := vm.tokCount
			for k := 0; k < cnt; k++ {
				vm.tokens[vm.tokCount] = frameBuf[depth][k]
				vm.tokCount++
			}
			e := vm.tokCount
			depth--
			if !emit(Token{kind: TokProc, start: s, end: e}) {
				return 0, 0, false
			}
			i++
			continue
		}
		if c == '[' {
			if !emit(Token{kind: TokLBracket}) {
				return 0, 0, false
			}
			i++
			continue
		}
		if c == ']' {
			if !emit(Token{kind: TokRBracket}) {
				return 0, 0, false
			}
			i++
			continue
		}

		start := i
		for i < n {
			ch := src[i]
			if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' ||
				ch == '{' || ch == '}' || ch == '[' || ch == ']' || ch == '%' {
				break
			}
			i++
		}
		word := src[start:i]
		if strings.HasPrefix(word, "/") {
			if !emit(Token{kind: TokLitName, sVal: word[1:]}) {
				return 0, 0, false
			}
		} else if iv, err := strconv.ParseInt(word, 10, 64); err == nil {
			if !emit(Token{kind: TokInt, iVal: iv}) {
				return 0, 0, false
			}
		} else if fv, err := strconv.ParseFloat(word, 64); err == nil {
			if !emit(Token{kind: TokReal, fVal: fv}) {
				return 0, 0, false
			}
		} else {
			if !emit(Token{kind: TokExecName, sVal: word}) {
				return 0, 0, false
			}
		}
	}

	if depth != 0 {
		return 0, 0, false
	}
	cnt := frameLen[0]
	if int(vm.tokCount)+cnt > maxTokens {
		return 0, 0, false
	}
	s := vm.tokCount
	for k := 0; k < cnt; k++ {
		vm.tokens[vm.tokCount] = frameBuf[0][k]
		vm.tokCount++
	}
	return s, vm.tokCount, true
}

func (vm *PSVM) push(v Value) bool {
	if vm.sp >= maxOpStack {
		return false
	}
	vm.opStack[vm.sp] = v
	vm.sp++
	return true
}

func (vm *PSVM) pop() (Value, bool) {
	if vm.sp == 0 {
		return Value{}, false
	}
	vm.sp--
	return vm.opStack[vm.sp], true
}

func asNum(v Value) (float64, bool) {
	if v.kind == ValInt {
		return float64(v.iVal), true
	}
	if v.kind == ValReal {
		return v.fVal, true
	}
	return 0, false
}

func (vm *PSVM) popNum() (float64, bool) {
	v, ok := vm.pop()
	if !ok {
		return 0, false
	}
	return asNum(v)
}

func (vm *PSVM) popInt() (int64, bool) {
	v, ok := vm.pop()
	if !ok {
		return 0, false
	}
	if v.kind == ValInt {
		return v.iVal, true
	}
	if v.kind == ValReal {
		return int64(v.fVal), true
	}
	return 0, false
}

func numVal(x float64, preferInt bool, iv int64) Value {
	if preferInt {
		return Value{kind: ValInt, iVal: iv}
	}
	return Value{kind: ValReal, fVal: x}
}

func (vm *PSVM) dictSet(dictIdx int, key string, val Value) bool {
	d := &vm.dicts[dictIdx]
	for i := 0; i < d.count; i++ {
		if d.entries[i].key == key {
			d.entries[i].val = val
			return true
		}
	}
	if d.count >= maxDictEntries {
		return false
	}
	d.entries[d.count] = DictEntry{key: key, val: val}
	d.count++
	return true
}

func (vm *PSVM) lookup(name string) (Value, bool) {
	for i := vm.dsp - 1; i >= 0; i-- {
		d := &vm.dicts[vm.dictStack[i]]
		for j := 0; j < d.count; j++ {
			if d.entries[j].key == name {
				return d.entries[j].val, true
			}
		}
	}
	return Value{}, false
}

func (vm *PSVM) addPath(seg PathSeg) bool {
	if vm.pathLen >= maxPathSegs {
		return false
	}
	vm.path[vm.pathLen] = seg
	vm.pathLen++
	return true
}

func (vm *PSVM) execRange(start, end int32) bool {
	for idx := start; idx < end; idx++ {
		if vm.exitDepth > 0 || vm.steps > 200000 {
			return true
		}
		vm.steps++
		tok := vm.tokens[idx]
		switch tok.kind {
		case TokInt:
			if !vm.push(Value{kind: ValInt, iVal: tok.iVal}) {
				return false
			}
		case TokReal:
			if !vm.push(Value{kind: ValReal, fVal: tok.fVal}) {
				return false
			}
		case TokLitName:
			if !vm.push(Value{kind: ValName, sVal: tok.sVal}) {
				return false
			}
		case TokProc:
			if !vm.push(Value{kind: ValProc, start: tok.start, end: tok.end}) {
				return false
			}
		case TokLBracket:
			if !vm.push(Value{kind: ValMark}) {
				return false
			}
		case TokRBracket:
			for vm.sp > 0 {
				v, _ := vm.pop()
				if v.kind == ValMark {
					break
				}
			}
		case TokExecName:
			if !vm.execName(tok.sVal) {
				return false
			}
		}
	}
	return true
}

func (vm *PSVM) execName(name string) bool {
	if v, ok := vm.lookup(name); ok {
		if v.kind == ValProc {
			return vm.execRange(v.start, v.end)
		}
		return vm.push(v)
	}

	switch name {
	case "true":
		return vm.push(Value{kind: ValBool, bVal: true})
	case "false":
		return vm.push(Value{kind: ValBool, bVal: false})
	case "def":
		val, ok1 := vm.pop()
		key, ok2 := vm.pop()
		if !ok1 || !ok2 || key.kind != ValName {
			return false
		}
		return vm.dictSet(vm.dictStack[vm.dsp-1], key.sVal, val)
	case "load":
		key, ok := vm.pop()
		if !ok || key.kind != ValName {
			return false
		}
		v, found := vm.lookup(key.sVal)
		if !found {
			return false
		}
		return vm.push(v)
	case "dict":
		_, ok := vm.popInt()
		if !ok || vm.numDicts >= maxDicts {
			return false
		}
		idx := vm.numDicts
		vm.dicts[idx].count = 0
		vm.numDicts++
		return vm.push(Value{kind: ValDict, dict: int16(idx)})
	case "begin":
		v, ok := vm.pop()
		if !ok || v.kind != ValDict || vm.dsp >= maxDicts {
			return false
		}
		vm.dictStack[vm.dsp] = int(v.dict)
		vm.dsp++
	case "end":
		if vm.dsp <= 2 {
			return false
		}
		vm.dsp--

	// Stack operators
	case "dup":
		if vm.sp == 0 {
			return false
		}
		return vm.push(vm.opStack[vm.sp-1])
	case "pop":
		_, ok := vm.pop()
		return ok
	case "exch":
		if vm.sp < 2 {
			return false
		}
		vm.opStack[vm.sp-1], vm.opStack[vm.sp-2] = vm.opStack[vm.sp-2], vm.opStack[vm.sp-1]
	case "index":
		k, ok := vm.popInt()
		if !ok || k < 0 || int(k) >= vm.sp {
			return false
		}
		return vm.push(vm.opStack[vm.sp-1-int(k)])
	case "roll":
		j, ok1 := vm.popInt()
		n, ok2 := vm.popInt()
		if !ok1 || !ok2 || n <= 0 || int(n) > vm.sp {
			return false
		}
		ni := int(n)
		ji := ((int(j) % ni) + ni) % ni
		if ji > 0 {
			base := vm.sp - ni
			var tmp [maxOpStack]Value
			for i := 0; i < ni; i++ {
				tmp[(i+ji)%ni] = vm.opStack[base+i]
			}
			for i := 0; i < ni; i++ {
				vm.opStack[base+i] = tmp[i]
			}
		}
	case "copy":
		n, ok := vm.popInt()
		if !ok || n < 0 || int(n) > vm.sp {
			return false
		}
		base := vm.sp - int(n)
		for i := 0; i < int(n); i++ {
			if !vm.push(vm.opStack[base+i]) {
				return false
			}
		}
	case "clear":
		vm.sp = 0
	case "count":
		return vm.push(Value{kind: ValInt, iVal: int64(vm.sp)})

	// Math operators
	case "add":
		b, ok1 := vm.pop()
		a, ok2 := vm.pop()
		if !ok1 || !ok2 {
			return false
		}
		fa, _ := asNum(a)
		fb, _ := asNum(b)
		return vm.push(numVal(fa+fb, a.kind == ValInt && b.kind == ValInt, a.iVal+b.iVal))
	case "sub":
		b, ok1 := vm.pop()
		a, ok2 := vm.pop()
		if !ok1 || !ok2 {
			return false
		}
		fa, _ := asNum(a)
		fb, _ := asNum(b)
		return vm.push(numVal(fa-fb, a.kind == ValInt && b.kind == ValInt, a.iVal-b.iVal))
	case "mul":
		b, ok1 := vm.pop()
		a, ok2 := vm.pop()
		if !ok1 || !ok2 {
			return false
		}
		fa, _ := asNum(a)
		fb, _ := asNum(b)
		return vm.push(numVal(fa*fb, a.kind == ValInt && b.kind == ValInt, a.iVal*b.iVal))
	case "div":
		b, ok1 := vm.popNum()
		a, ok2 := vm.popNum()
		if !ok1 || !ok2 || b == 0 {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: a / b})
	case "idiv":
		b, ok1 := vm.popInt()
		a, ok2 := vm.popInt()
		if !ok1 || !ok2 || b == 0 {
			return false
		}
		return vm.push(Value{kind: ValInt, iVal: a / b})
	case "mod":
		b, ok1 := vm.popInt()
		a, ok2 := vm.popInt()
		if !ok1 || !ok2 || b == 0 {
			return false
		}
		return vm.push(Value{kind: ValInt, iVal: a % b})
	case "neg":
		a, ok := vm.pop()
		if !ok {
			return false
		}
		if a.kind == ValInt {
			return vm.push(Value{kind: ValInt, iVal: -a.iVal})
		}
		return vm.push(Value{kind: ValReal, fVal: -a.fVal})
	case "abs":
		a, ok := vm.pop()
		if !ok {
			return false
		}
		if a.kind == ValInt {
			v := a.iVal
			if v < 0 {
				v = -v
			}
			return vm.push(Value{kind: ValInt, iVal: v})
		}
		return vm.push(Value{kind: ValReal, fVal: math.Abs(a.fVal)})
	case "sqrt":
		a, ok := vm.popNum()
		if !ok || a < 0 {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: math.Sqrt(a)})
	case "sin":
		a, ok := vm.popNum()
		if !ok {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: math.Sin(a * math.Pi / 180.0)})
	case "cos":
		a, ok := vm.popNum()
		if !ok {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: math.Cos(a * math.Pi / 180.0)})
	case "floor":
		a, ok := vm.popNum()
		if !ok {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: math.Floor(a)})
	case "ceiling":
		a, ok := vm.popNum()
		if !ok {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: math.Ceil(a)})
	case "round":
		a, ok := vm.popNum()
		if !ok {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: math.Floor(a + 0.5)})
	case "cvi":
		a, ok := vm.popInt()
		if !ok {
			return false
		}
		return vm.push(Value{kind: ValInt, iVal: a})
	case "cvr":
		a, ok := vm.popNum()
		if !ok {
			return false
		}
		return vm.push(Value{kind: ValReal, fVal: a})

	// Comparisons & logic
	case "eq", "ne", "lt", "gt", "le", "ge":
		b, ok1 := vm.pop()
		a, ok2 := vm.pop()
		if !ok1 || !ok2 {
			return false
		}
		fa, _ := asNum(a)
		fb, _ := asNum(b)
		var res bool
		switch name {
		case "eq":
			if a.kind == ValBool && b.kind == ValBool {
				res = a.bVal == b.bVal
			} else if a.kind == ValName && b.kind == ValName {
				res = a.sVal == b.sVal
			} else {
				res = fa == fb
			}
		case "ne":
			res = fa != fb
		case "lt":
			res = fa < fb
		case "gt":
			res = fa > fb
		case "le":
			res = fa <= fb
		case "ge":
			res = fa >= fb
		}
		return vm.push(Value{kind: ValBool, bVal: res})
	case "and":
		b, ok1 := vm.pop()
		a, ok2 := vm.pop()
		if !ok1 || !ok2 {
			return false
		}
		if a.kind == ValBool && b.kind == ValBool {
			return vm.push(Value{kind: ValBool, bVal: a.bVal && b.bVal})
		}
		return vm.push(Value{kind: ValInt, iVal: a.iVal & b.iVal})
	case "or":
		b, ok1 := vm.pop()
		a, ok2 := vm.pop()
		if !ok1 || !ok2 {
			return false
		}
		if a.kind == ValBool && b.kind == ValBool {
			return vm.push(Value{kind: ValBool, bVal: a.bVal || b.bVal})
		}
		return vm.push(Value{kind: ValInt, iVal: a.iVal | b.iVal})
	case "not":
		a, ok := vm.pop()
		if !ok {
			return false
		}
		if a.kind == ValBool {
			return vm.push(Value{kind: ValBool, bVal: !a.bVal})
		}
		return vm.push(Value{kind: ValInt, iVal: ^a.iVal})

	// Control flow
	case "exec":
		p, ok := vm.pop()
		if !ok {
			return false
		}
		if p.kind == ValProc {
			return vm.execRange(p.start, p.end)
		}
		if p.kind == ValName {
			return vm.execName(p.sVal)
		}
		return vm.push(p)
	case "if":
		p, ok1 := vm.pop()
		cond, ok2 := vm.pop()
		if !ok1 || !ok2 || p.kind != ValProc || cond.kind != ValBool {
			return false
		}
		if cond.bVal {
			return vm.execRange(p.start, p.end)
		}
	case "ifelse":
		pf, ok1 := vm.pop()
		pt, ok2 := vm.pop()
		cond, ok3 := vm.pop()
		if !ok1 || !ok2 || !ok3 || pt.kind != ValProc || pf.kind != ValProc || cond.kind != ValBool {
			return false
		}
		if cond.bVal {
			return vm.execRange(pt.start, pt.end)
		}
		return vm.execRange(pf.start, pf.end)
	case "repeat":
		p, ok1 := vm.pop()
		n, ok2 := vm.popInt()
		if !ok1 || !ok2 || p.kind != ValProc {
			return false
		}
		for i := int64(0); i < n; i++ {
			if !vm.execRange(p.start, p.end) {
				return false
			}
			if vm.exitDepth > 0 {
				vm.exitDepth--
				break
			}
		}
	case "for":
		p, ok1 := vm.pop()
		limV, ok2 := vm.pop()
		incV, ok3 := vm.pop()
		initV, ok4 := vm.pop()
		if !ok1 || !ok2 || !ok3 || !ok4 || p.kind != ValProc {
			return false
		}
		if initV.kind == ValInt && incV.kind == ValInt && limV.kind == ValInt {
			cur := initV.iVal
			inc := incV.iVal
			lim := limV.iVal
			for (inc > 0 && cur <= lim) || (inc < 0 && cur >= lim) {
				if !vm.push(Value{kind: ValInt, iVal: cur}) {
					return false
				}
				if !vm.execRange(p.start, p.end) {
					return false
				}
				if vm.exitDepth > 0 {
					vm.exitDepth--
					break
				}
				cur += inc
			}
		} else {
			cur, _ := asNum(initV)
			inc, _ := asNum(incV)
			lim, _ := asNum(limV)
			for (inc > 0 && cur <= lim+1e-9) || (inc < 0 && cur >= lim-1e-9) {
				if !vm.push(Value{kind: ValReal, fVal: cur}) {
					return false
				}
				if !vm.execRange(p.start, p.end) {
					return false
				}
				if vm.exitDepth > 0 {
					vm.exitDepth--
					break
				}
				cur += inc
			}
		}
	case "exit":
		vm.exitDepth++

	// Graphics state & CTM
	case "gsave":
		if vm.gsp >= maxGStack {
			return false
		}
		vm.gstack[vm.gsp] = vm.gs
		vm.gsp++
	case "grestore":
		if vm.gsp > 0 {
			vm.gsp--
			vm.gs = vm.gstack[vm.gsp]
		}
	case "initmatrix":
		vm.gs.ctm = identMatrix()
	case "translate":
		ty, ok1 := vm.popNum()
		tx, ok2 := vm.popNum()
		if !ok1 || !ok2 {
			return false
		}
		vm.gs.ctm = mulMatrix(Matrix{1, 0, 0, 1, tx, ty}, vm.gs.ctm)
	case "scale":
		sy, ok1 := vm.popNum()
		sx, ok2 := vm.popNum()
		if !ok1 || !ok2 {
			return false
		}
		vm.gs.ctm = mulMatrix(Matrix{sx, 0, 0, sy, 0, 0}, vm.gs.ctm)
	case "rotate":
		deg, ok := vm.popNum()
		if !ok {
			return false
		}
		rad := deg * math.Pi / 180.0
		c := math.Cos(rad)
		s := math.Sin(rad)
		vm.gs.ctm = mulMatrix(Matrix{c, s, -s, c, 0, 0}, vm.gs.ctm)

	// Path construction
	case "newpath":
		vm.pathLen = 0
		vm.gs.hasCur = false
	case "moveto":
		y, ok1 := vm.popNum()
		x, ok2 := vm.popNum()
		if !ok1 || !ok2 {
			return false
		}
		px, py := transformPt(vm.gs.ctm, x, y)
		if !vm.addPath(PathSeg{kind: SegMove, x1: px, y1: py}) {
			return false
		}
		vm.gs.curX, vm.gs.curY = px, py
		vm.gs.subStartX, vm.gs.subStartY = px, py
		vm.gs.hasCur = true
	case "rmoveto":
		dy, ok1 := vm.popNum()
		dx, ok2 := vm.popNum()
		if !ok1 || !ok2 || !vm.gs.hasCur {
			return false
		}
		px := vm.gs.curX + vm.gs.ctm[0]*dx + vm.gs.ctm[2]*dy
		py := vm.gs.curY + vm.gs.ctm[1]*dx + vm.gs.ctm[3]*dy
		if !vm.addPath(PathSeg{kind: SegMove, x1: px, y1: py}) {
			return false
		}
		vm.gs.curX, vm.gs.curY = px, py
		vm.gs.subStartX, vm.gs.subStartY = px, py
	case "lineto":
		y, ok1 := vm.popNum()
		x, ok2 := vm.popNum()
		if !ok1 || !ok2 {
			return false
		}
		px, py := transformPt(vm.gs.ctm, x, y)
		if !vm.addPath(PathSeg{kind: SegLine, x1: px, y1: py}) {
			return false
		}
		vm.gs.curX, vm.gs.curY = px, py
		vm.gs.hasCur = true
	case "rlineto":
		dy, ok1 := vm.popNum()
		dx, ok2 := vm.popNum()
		if !ok1 || !ok2 || !vm.gs.hasCur {
			return false
		}
		px := vm.gs.curX + vm.gs.ctm[0]*dx + vm.gs.ctm[2]*dy
		py := vm.gs.curY + vm.gs.ctm[1]*dx + vm.gs.ctm[3]*dy
		if !vm.addPath(PathSeg{kind: SegLine, x1: px, y1: py}) {
			return false
		}
		vm.gs.curX, vm.gs.curY = px, py
	case "curveto":
		y3, ok1 := vm.popNum()
		x3, ok2 := vm.popNum()
		y2, ok3 := vm.popNum()
		x2, ok4 := vm.popNum()
		y1, ok5 := vm.popNum()
		x1, ok6 := vm.popNum()
		if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !ok6 {
			return false
		}
		px1, py1 := transformPt(vm.gs.ctm, x1, y1)
		px2, py2 := transformPt(vm.gs.ctm, x2, y2)
		px3, py3 := transformPt(vm.gs.ctm, x3, y3)
		if !vm.addPath(PathSeg{kind: SegCurve, x1: px1, y1: py1, x2: px2, y2: py2, x3: px3, y3: py3}) {
			return false
		}
		vm.gs.curX, vm.gs.curY = px3, py3
		vm.gs.hasCur = true
	case "rcurveto":
		dy3, ok1 := vm.popNum()
		dx3, ok2 := vm.popNum()
		dy2, ok3 := vm.popNum()
		dx2, ok4 := vm.popNum()
		dy1, ok5 := vm.popNum()
		dx1, ok6 := vm.popNum()
		if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 || !ok6 || !vm.gs.hasCur {
			return false
		}
		bx, by := vm.gs.curX, vm.gs.curY
		px1 := bx + vm.gs.ctm[0]*dx1 + vm.gs.ctm[2]*dy1
		py1 := by + vm.gs.ctm[1]*dx1 + vm.gs.ctm[3]*dy1
		px2 := bx + vm.gs.ctm[0]*dx2 + vm.gs.ctm[2]*dy2
		py2 := by + vm.gs.ctm[1]*dx2 + vm.gs.ctm[3]*dy2
		px3 := bx + vm.gs.ctm[0]*dx3 + vm.gs.ctm[2]*dy3
		py3 := by + vm.gs.ctm[1]*dx3 + vm.gs.ctm[3]*dy3
		if !vm.addPath(PathSeg{kind: SegCurve, x1: px1, y1: py1, x2: px2, y2: py2, x3: px3, y3: py3}) {
			return false
		}
		vm.gs.curX, vm.gs.curY = px3, py3
	case "arc":
		ang2, ok1 := vm.popNum()
		ang1, ok2 := vm.popNum()
		r, ok3 := vm.popNum()
		cy, ok4 := vm.popNum()
		cx, ok5 := vm.popNum()
		if !ok1 || !ok2 || !ok3 || !ok4 || !ok5 {
			return false
		}
		for ang2 < ang1 {
			ang2 += 360.0
		}
		sx := cx + r*math.Cos(ang1*math.Pi/180.0)
		sy := cy + r*math.Sin(ang1*math.Pi/180.0)
		tx, ty := transformPt(vm.gs.ctm, sx, sy)
		if !vm.gs.hasCur {
			if !vm.addPath(PathSeg{kind: SegMove, x1: tx, y1: ty}) {
				return false
			}
			vm.gs.subStartX, vm.gs.subStartY = tx, ty
		} else {
			if !vm.addPath(PathSeg{kind: SegLine, x1: tx, y1: ty}) {
				return false
			}
		}
		vm.gs.curX, vm.gs.curY = tx, ty
		vm.gs.hasCur = true
		cur := ang1
		for cur < ang2-1e-6 {
			next := cur + 90.0
			if next > ang2 {
				next = ang2
			}
			a1 := cur * math.Pi / 180.0
			a2 := next * math.Pi / 180.0
			k := (4.0 / 3.0) * math.Tan((a2-a1)/4.0)
			c1, s1 := math.Cos(a1), math.Sin(a1)
			c2, s2 := math.Cos(a2), math.Sin(a2)
			p1x, p1y := transformPt(vm.gs.ctm, cx+r*(c1-k*s1), cy+r*(s1+k*c1))
			p2x, p2y := transformPt(vm.gs.ctm, cx+r*(c2+k*s2), cy+r*(s2-k*c2))
			p3x, p3y := transformPt(vm.gs.ctm, cx+r*c2, cy+r*s2)
			if !vm.addPath(PathSeg{kind: SegCurve, x1: p1x, y1: p1y, x2: p2x, y2: p2y, x3: p3x, y3: p3y}) {
				return false
			}
			vm.gs.curX, vm.gs.curY = p3x, p3y
			cur = next
		}
	case "closepath":
		if vm.gs.hasCur {
			if !vm.addPath(PathSeg{kind: SegClose}) {
				return false
			}
			vm.gs.curX, vm.gs.curY = vm.gs.subStartX, vm.gs.subStartY
		}
	case "pathbbox":
		st := computePathStats(vm.path[:vm.pathLen])
		if !st.bbox.valid {
			return false
		}
		if !vm.push(Value{kind: ValReal, fVal: st.bbox.minX}) ||
			!vm.push(Value{kind: ValReal, fVal: st.bbox.minY}) ||
			!vm.push(Value{kind: ValReal, fVal: st.bbox.maxX}) ||
			!vm.push(Value{kind: ValReal, fVal: st.bbox.maxY}) {
			return false
		}
	default:
		return false
	}
	return true
}

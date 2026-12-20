package main

type Parser struct {
	src   []byte
	lex   *LexResult
	arena *AstArena
	pos   int
}

func (p *Parser) cur() Token {
	if p.pos >= p.lex.Count {
		return Token{Kind: TokEOF}
	}
	return p.lex.Tokens[p.pos]
}

func (p *Parser) peek(offset int) Token {
	idx := p.pos + offset
	if idx < 0 || idx >= p.lex.Count {
		return Token{Kind: TokEOF}
	}
	return p.lex.Tokens[idx]
}

func (p *Parser) advance() Token {
	t := p.cur()
	if p.pos < p.lex.Count-1 {
		p.pos++
	}
	return t
}

func (p *Parser) match(k TokenKind) bool {
	if p.cur().Kind == k {
		p.advance()
		return true
	}
	return false
}

func (p *Parser) expect(k TokenKind) Token {
	if p.cur().Kind == k {
		return p.advance()
	}
	p.arena.ParseErrors++
	return p.cur()
}

func (p *Parser) tokTextEq(t Token, lit string) bool {
	if int(t.End-t.Start) != len(lit) {
		return false
	}
	for i := 0; i < len(lit); i++ {
		if p.src[t.Start+uint32(i)] != lit[i] {
			return false
		}
	}
	return true
}

func (p *Parser) classifyAttr(t Token) AttrKind {
	switch {
	case p.tokTextEq(t, "vertex"):
		return AttrVertex
	case p.tokTextEq(t, "fragment"):
		return AttrFragment
	case p.tokTextEq(t, "compute"):
		return AttrCompute
	case p.tokTextEq(t, "workgroup_size"):
		return AttrWorkgroupSize
	case p.tokTextEq(t, "group"):
		return AttrGroup
	case p.tokTextEq(t, "binding"):
		return AttrBinding
	case p.tokTextEq(t, "location"):
		return AttrLocation
	case p.tokTextEq(t, "builtin"):
		return AttrBuiltin
	case p.tokTextEq(t, "interpolate"):
		return AttrInterpolate
	case p.tokTextEq(t, "align"):
		return AttrAlign
	case p.tokTextEq(t, "size"):
		return AttrSize
	case p.tokTextEq(t, "invariant"):
		return AttrInvariant
	case p.tokTextEq(t, "must_use"):
		return AttrMustUse
	case p.tokTextEq(t, "id"):
		return AttrId
	case p.tokTextEq(t, "const"):
		return AttrConst
	default:
		return AttrUnknown
	}
}

func (p *Parser) parseModule() {
	p.arena.Reset()
	for p.cur().Kind != TokEOF {
		if p.match(TokSemicolon) {
			continue
		}
		startPos := p.pos
		p.parseGlobalDecl()
		if p.pos == startPos {
			// Error recovery: advance past unexpected token
			p.arena.ParseErrors++
			p.advance()
		}
	}
}

func (p *Parser) parseAttributes() (int32, int32) {
	var buf [16]int32
	n := 0
	for p.cur().Kind == TokAt {
		p.advance() // consume '@'
		nameTok := p.advance()
		attr := AttrNode{
			Kind:      p.classifyAttr(nameTok),
			NameStart: nameTok.Start,
			NameEnd:   nameTok.End,
		}
		if p.match(TokLParen) {
			var args [8]int32
			ac := 0
			for p.cur().Kind != TokRParen && p.cur().Kind != TokEOF {
				if attr.Kind == AttrBuiltin || attr.Kind == AttrInterpolate || attr.Kind == AttrDiagnostic {
					idTok := p.advance()
					if attr.IdentEnd == 0 {
						attr.IdentStart = idTok.Start
						attr.IdentEnd = idTok.End
					}
					if p.match(TokLParen) {
						// nested diagnostic rule like diagnostic(off, derivative_uniformity)
						for p.cur().Kind != TokRParen && p.cur().Kind != TokEOF {
							p.advance()
						}
						p.match(TokRParen)
					}
				} else {
					e := p.parseExpr(0)
					if ac < len(args) {
						args[ac] = e
						ac++
					}
				}
				if !p.match(TokComma) {
					break
				}
			}
			p.expect(TokRParen)
			attr.ArgsStart = p.arena.ChildCount
			for k := 0; k < ac; k++ {
				p.arena.PushChild(args[k])
			}
			attr.ArgsCount = p.arena.ChildCount - attr.ArgsStart
		}
		id := p.arena.AddAttr(attr)
		if n < len(buf) {
			buf[n] = id
			n++
		}
	}
	start := p.arena.ChildCount
	for k := 0; k < n; k++ {
		p.arena.PushChild(buf[k])
	}
	return start, p.arena.ChildCount - start
}

// Placeholder constant not in enum for helper check
const AttrDiagnostic AttrKind = 250

func (p *Parser) parseGlobalDecl() {
	attrsStart, attrsCount := p.parseAttributes()
	tok := p.cur()

	switch tok.Kind {
	case TokEnable:
		p.advance()
		ext := p.advance()
		for p.match(TokComma) {
			p.advance()
		}
		p.match(TokSemicolon)
		p.arena.AddDecl(DeclNode{
			Kind:      DeclEnable,
			NameStart: ext.Start,
			NameEnd:   ext.End,
		})
	case TokRequires:
		p.advance()
		ext := p.advance()
		for p.match(TokComma) {
			p.advance()
		}
		p.match(TokSemicolon)
		p.arena.AddDecl(DeclNode{
			Kind:      DeclRequires,
			NameStart: ext.Start,
			NameEnd:   ext.End,
		})
	case TokDiagnostic:
		p.advance()
		if p.match(TokLParen) {
			for p.cur().Kind != TokRParen && p.cur().Kind != TokEOF {
				p.advance()
			}
			p.expect(TokRParen)
		}
		p.match(TokSemicolon)
		p.arena.AddDecl(DeclNode{Kind: DeclDiagnostic})
	case TokConstAssert:
		p.advance()
		e := p.parseExpr(0)
		p.match(TokSemicolon)
		p.arena.AddDecl(DeclNode{Kind: DeclConstAssert, InitExpr: e})
	case TokAlias:
		p.advance()
		name := p.advance()
		p.expect(TokAssign)
		ty := p.parseType()
		p.match(TokSemicolon)
		p.arena.AddDecl(DeclNode{
			Kind:      DeclAlias,
			NameStart: name.Start,
			NameEnd:   name.End,
			TypeNode:  ty,
		})
	case TokStruct:
		p.parseStructDecl(attrsStart, attrsCount)
	case TokVar:
		p.parseGlobalVarDecl(attrsStart, attrsCount)
	case TokConst:
		p.parseGlobalConstOrOverride(DeclGlobalConst, attrsStart, attrsCount)
	case TokOverride:
		p.parseGlobalConstOrOverride(DeclOverride, attrsStart, attrsCount)
	case TokFn:
		p.parseFuncDecl(attrsStart, attrsCount)
	default:
		p.arena.ParseErrors++
		p.advance()
	}
}

func (p *Parser) parseStructDecl(attrsStart, attrsCount int32) {
	p.expect(TokStruct)
	name := p.advance()
	p.expect(TokLBrace)

	mark := p.arena.ScratchTop
	for p.cur().Kind != TokRBrace && p.cur().Kind != TokEOF {
		faStart, faCount := p.parseAttributes()
		fName := p.advance()
		p.expect(TokColon)
		fType := p.parseType()
		fid := p.arena.AddField(FieldNode{
			NameStart:  fName.Start,
			NameEnd:    fName.End,
			TypeNode:   fType,
			AttrsStart: faStart,
			AttrsCount: faCount,
		})
		p.arena.PushScratch(fid)
		if !p.match(TokComma) {
			break
		}
	}
	p.expect(TokRBrace)
	p.match(TokSemicolon)

	listStart, listCount := p.arena.CommitScratch(mark)
	p.arena.AddDecl(DeclNode{
		Kind:       DeclStruct,
		NameStart:  name.Start,
		NameEnd:    name.End,
		AttrsStart: attrsStart,
		AttrsCount: attrsCount,
		ListStart:  listStart,
		ListCount:  listCount,
		TypeNode:   -1,
		InitExpr:   -1,
		BodyStmt:   -1,
	})
}

func (p *Parser) parseVarQualifier() (TokenKind, TokenKind) {
	addr := TokEOF
	acc := TokEOF
	if p.match(TokTemplateStart) {
		addr = p.advance().Kind
		if p.match(TokComma) {
			acc = p.advance().Kind
		}
		p.expect(TokTemplateEnd)
	}
	return addr, acc
}

func (p *Parser) parseGlobalVarDecl(attrsStart, attrsCount int32) {
	p.expect(TokVar)
	addr, acc := p.parseVarQualifier()
	name := p.advance()
	ty := int32(-1)
	if p.match(TokColon) {
		ty = p.parseType()
	}
	initExpr := int32(-1)
	if p.match(TokAssign) {
		initExpr = p.parseExpr(0)
	}
	p.expect(TokSemicolon)
	p.arena.AddDecl(DeclNode{
		Kind:       DeclGlobalVar,
		NameStart:  name.Start,
		NameEnd:    name.End,
		AttrsStart: attrsStart,
		AttrsCount: attrsCount,
		TypeNode:   ty,
		InitExpr:   initExpr,
		BodyStmt:   -1,
		AddrSpace:  addr,
		AccessMode: acc,
	})
}

func (p *Parser) parseGlobalConstOrOverride(kind DeclKind, attrsStart, attrsCount int32) {
	p.advance()
	name := p.advance()
	ty := int32(-1)
	if p.match(TokColon) {
		ty = p.parseType()
	}
	initExpr := int32(-1)
	if p.match(TokAssign) {
		initExpr = p.parseExpr(0)
	}
	p.expect(TokSemicolon)
	p.arena.AddDecl(DeclNode{
		Kind:       kind,
		NameStart:  name.Start,
		NameEnd:    name.End,
		AttrsStart: attrsStart,
		AttrsCount: attrsCount,
		TypeNode:   ty,
		InitExpr:   initExpr,
		BodyStmt:   -1,
	})
}

func (p *Parser) parseFuncDecl(attrsStart, attrsCount int32) {
	p.expect(TokFn)
	name := p.advance()
	p.expect(TokLParen)

	var params [32]int32
	pc := 0
	for p.cur().Kind != TokRParen && p.cur().Kind != TokEOF {
		paStart, paCount := p.parseAttributes()
		pName := p.advance()
		p.expect(TokColon)
		pType := p.parseType()
		pid := p.arena.AddParam(ParamNode{
			NameStart:  pName.Start,
			NameEnd:    pName.End,
			TypeNode:   pType,
			AttrsStart: paStart,
			AttrsCount: paCount,
		})
		if pc < len(params) {
			params[pc] = pid
			pc++
		}
		if !p.match(TokComma) {
			break
		}
	}
	p.expect(TokRParen)

	var retAttrsStart, retAttrsCount int32
	retType := int32(-1)
	if p.match(TokArrow) {
		retAttrsStart, retAttrsCount = p.parseAttributes()
		retType = p.parseType()
	}

	body := p.parseBlock()
	listStart := p.arena.ChildCount
	for k := 0; k < pc; k++ {
		p.arena.PushChild(params[k])
	}
	listCount := p.arena.ChildCount - listStart
	p.arena.AddDecl(DeclNode{
		Kind:          DeclFunc,
		NameStart:     name.Start,
		NameEnd:       name.End,
		AttrsStart:    attrsStart,
		AttrsCount:    attrsCount,
		RetAttrsStart: retAttrsStart,
		RetAttrsCount: retAttrsCount,
		TypeNode:      retType,
		InitExpr:      -1,
		BodyStmt:      body,
		ListStart:     listStart,
		ListCount:     listCount,
	})
}

func (p *Parser) parseType() int32 {
	base := p.advance()
	tn := TypeNode{
		NameStart:    base.Start,
		NameEnd:      base.End,
		BaseKind:     base.Kind,
		ArrayLenExpr: -1,
	}

	if p.match(TokTemplateStart) {
		var targs [8]int32
		tc := 0
		if base.Kind == TokPtr {
			// ptr<address_space, type [, access_mode]>
			tn.AddrSpace = p.advance().Kind
			if p.match(TokComma) {
				elem := p.parseType()
				targs[tc] = elem
				tc++
			}
			if p.match(TokComma) {
				tn.AccessMode = p.advance().Kind
			}
		} else if base.Kind == TokArray {
			// array<elem_type [, count_expr]>
			elem := p.parseType()
			targs[tc] = elem
			tc++
			if p.match(TokComma) {
				tn.ArrayLenExpr = p.parseExpr(0)
			}
		} else if base.Kind == TokTextureStorage2d {
			// texture_storage_2d<format, access>
			fmtTok := p.advance()
			ft := p.arena.AddType(TypeNode{NameStart: fmtTok.Start, NameEnd: fmtTok.End, BaseKind: fmtTok.Kind, ArrayLenExpr: -1})
			targs[tc] = ft
			tc++
			if p.match(TokComma) {
				tn.AccessMode = p.advance().Kind
			}
		} else {
			for p.cur().Kind != TokTemplateEnd && p.cur().Kind != TokEOF {
				argT := p.parseType()
				if tc < len(targs) {
					targs[tc] = argT
					tc++
				}
				if !p.match(TokComma) {
					break
				}
			}
		}
		p.match(TokComma) // optional trailing comma
		p.expect(TokTemplateEnd)
		tn.TmplArgsStart = p.arena.ChildCount
		for k := 0; k < tc; k++ {
			p.arena.PushChild(targs[k])
		}
		tn.TmplArgsCount = p.arena.ChildCount - tn.TmplArgsStart
	}

	return p.arena.AddType(tn)
}

func (p *Parser) parseBlock() int32 {
	p.expect(TokLBrace)
	mark := p.arena.ScratchTop
	for p.cur().Kind != TokRBrace && p.cur().Kind != TokEOF {
		if p.match(TokSemicolon) {
			continue
		}
		startPos := p.pos
		s := p.parseStmt()
		if s >= 0 {
			p.arena.PushScratch(s)
		}
		if p.pos == startPos {
			p.arena.ParseErrors++
			p.advance()
		}
	}
	p.expect(TokRBrace)
	ls, lc := p.arena.CommitScratch(mark)
	return p.arena.AddStmt(StmtNode{
		Kind:      StmtBlock,
		ExprA:     -1,
		ExprB:     -1,
		BodyA:     -1,
		BodyB:     -1,
		TypeNode:  -1,
		ListStart: ls,
		ListCount: lc,
	})
}

func (p *Parser) parseStmt() int32 {
	tok := p.cur()
	switch tok.Kind {
	case TokLBrace:
		return p.parseBlock()
	case TokVar:
		return p.parseLocalVarStmt(true)
	case TokLet:
		return p.parseLocalBindingStmt(StmtLet, true)
	case TokConst:
		return p.parseLocalBindingStmt(StmtConst, true)
	case TokReturn:
		p.advance()
		expr := int32(-1)
		if p.cur().Kind != TokSemicolon && p.cur().Kind != TokRBrace {
			expr = p.parseExpr(0)
		}
		p.match(TokSemicolon)
		return p.arena.AddStmt(StmtNode{Kind: StmtReturn, ExprA: expr, ExprB: -1, BodyA: -1, BodyB: -1, TypeNode: -1})
	case TokIf:
		return p.parseIfStmt()
	case TokFor:
		return p.parseForStmt()
	case TokWhile:
		return p.parseWhileStmt()
	case TokLoop:
		return p.parseLoopStmt()
	case TokSwitch:
		return p.parseSwitchStmt()
	case TokBreak:
		p.advance()
		if p.match(TokIf) {
			cond := p.parseExpr(0)
			p.match(TokSemicolon)
			return p.arena.AddStmt(StmtNode{Kind: StmtBreakIf, ExprA: cond, ExprB: -1, BodyA: -1, BodyB: -1, TypeNode: -1})
		}
		p.match(TokSemicolon)
		return p.arena.AddStmt(StmtNode{Kind: StmtBreak, ExprA: -1, ExprB: -1, BodyA: -1, BodyB: -1, TypeNode: -1})
	case TokContinue:
		p.advance()
		p.match(TokSemicolon)
		return p.arena.AddStmt(StmtNode{Kind: StmtContinue, ExprA: -1, ExprB: -1, BodyA: -1, BodyB: -1, TypeNode: -1})
	case TokDiscard:
		p.advance()
		p.match(TokSemicolon)
		return p.arena.AddStmt(StmtNode{Kind: StmtDiscard, ExprA: -1, ExprB: -1, BodyA: -1, BodyB: -1, TypeNode: -1})
	case TokUnderscore:
		p.advance()
		p.expect(TokAssign)
		rhs := p.parseExpr(0)
		p.match(TokSemicolon)
		return p.arena.AddStmt(StmtNode{Kind: StmtPhony, ExprA: rhs, ExprB: -1, BodyA: -1, BodyB: -1, TypeNode: -1})
	case TokContinuing:
		p.advance()
		return p.parseBlock()
	default:
		return p.parseSimpleStmt(true)
	}
}

func (p *Parser) parseLocalVarStmt(consumeSemi bool) int32 {
	p.expect(TokVar)
	addr, acc := p.parseVarQualifier()
	name := p.advance()
	ty := int32(-1)
	if p.match(TokColon) {
		ty = p.parseType()
	}
	initExpr := int32(-1)
	if p.match(TokAssign) {
		initExpr = p.parseExpr(0)
	}
	if consumeSemi {
		p.match(TokSemicolon)
	}
	return p.arena.AddStmt(StmtNode{
		Kind:       StmtVar,
		NameStart:  name.Start,
		NameEnd:    name.End,
		TypeNode:   ty,
		ExprA:      initExpr,
		ExprB:      -1,
		BodyA:      -1,
		BodyB:      -1,
		AddrSpace:  addr,
		AccessMode: acc,
	})
}

func (p *Parser) parseLocalBindingStmt(kind StmtKind, consumeSemi bool) int32 {
	p.advance()
	name := p.advance()
	ty := int32(-1)
	if p.match(TokColon) {
		ty = p.parseType()
	}
	initExpr := int32(-1)
	if p.match(TokAssign) {
		initExpr = p.parseExpr(0)
	}
	if consumeSemi {
		p.match(TokSemicolon)
	}
	return p.arena.AddStmt(StmtNode{
		Kind:      kind,
		NameStart: name.Start,
		NameEnd:   name.End,
		TypeNode:  ty,
		ExprA:     initExpr,
		ExprB:     -1,
		BodyA:     -1,
		BodyB:     -1,
	})
}

func (p *Parser) parseSimpleStmt(consumeSemi bool) int32 {
	lhs := p.parseExpr(0)
	cur := p.cur()
	if cur.Kind.IsAssignOp() {
		op := p.advance().Kind
		rhs := p.parseExpr(0)
		if consumeSemi {
			p.match(TokSemicolon)
		}
		return p.arena.AddStmt(StmtNode{
			Kind:     StmtAssign,
			Op:       op,
			ExprA:    lhs,
			ExprB:    rhs,
			BodyA:    -1,
			BodyB:    -1,
			TypeNode: -1,
		})
	}
	if cur.Kind == TokPlusPlus || cur.Kind == TokMinusMinus {
		op := p.advance().Kind
		if consumeSemi {
			p.match(TokSemicolon)
		}
		return p.arena.AddStmt(StmtNode{
			Kind:     StmtIncDec,
			Op:       op,
			ExprA:    lhs,
			ExprB:    -1,
			BodyA:    -1,
			BodyB:    -1,
			TypeNode: -1,
		})
	}
	if consumeSemi {
		p.match(TokSemicolon)
	}
	return p.arena.AddStmt(StmtNode{
		Kind:     StmtExpr,
		ExprA:    lhs,
		ExprB:    -1,
		BodyA:    -1,
		BodyB:    -1,
		TypeNode: -1,
	})
}

func (p *Parser) parseIfStmt() int32 {
	p.expect(TokIf)
	cond := p.parseExpr(0)
	thenBlock := p.parseBlock()
	elseStmt := int32(-1)
	if p.match(TokElse) {
		if p.cur().Kind == TokIf {
			elseStmt = p.parseIfStmt()
		} else {
			elseStmt = p.parseBlock()
		}
	}
	return p.arena.AddStmt(StmtNode{
		Kind:     StmtIf,
		ExprA:    cond,
		ExprB:    -1,
		BodyA:    thenBlock,
		BodyB:    elseStmt,
		TypeNode: -1,
	})
}

func (p *Parser) parseForStmt() int32 {
	p.expect(TokFor)
	p.expect(TokLParen)
	initStmt := int32(-1)
	if p.cur().Kind != TokSemicolon {
		if p.cur().Kind == TokVar {
			initStmt = p.parseLocalVarStmt(false)
		} else if p.cur().Kind == TokLet {
			initStmt = p.parseLocalBindingStmt(StmtLet, false)
		} else {
			initStmt = p.parseSimpleStmt(false)
		}
	}
	p.expect(TokSemicolon)
	condExpr := int32(-1)
	if p.cur().Kind != TokSemicolon {
		condExpr = p.parseExpr(0)
	}
	p.expect(TokSemicolon)
	updateStmt := int32(-1)
	if p.cur().Kind != TokRParen {
		updateStmt = p.parseSimpleStmt(false)
	}
	p.expect(TokRParen)
	body := p.parseBlock()
	// Pack initStmt and updateStmt into Children
	ls := p.arena.ChildCount
	p.arena.PushChild(initStmt)
	p.arena.PushChild(updateStmt)
	lc := p.arena.ChildCount - ls
	return p.arena.AddStmt(StmtNode{
		Kind:      StmtFor,
		ExprA:     condExpr,
		ExprB:     -1,
		BodyA:     body,
		BodyB:     updateStmt,
		ListStart: ls,
		ListCount: lc,
		TypeNode:  -1,
	})
}

func (p *Parser) parseWhileStmt() int32 {
	p.expect(TokWhile)
	cond := p.parseExpr(0)
	body := p.parseBlock()
	return p.arena.AddStmt(StmtNode{
		Kind:     StmtWhile,
		ExprA:    cond,
		ExprB:    -1,
		BodyA:    body,
		BodyB:    -1,
		TypeNode: -1,
	})
}

func (p *Parser) parseLoopStmt() int32 {
	p.expect(TokLoop)
	p.expect(TokLBrace)
	mark := p.arena.ScratchTop
	contBlock := int32(-1)
	for p.cur().Kind != TokRBrace && p.cur().Kind != TokEOF {
		if p.cur().Kind == TokContinuing {
			p.advance()
			contBlock = p.parseBlock()
			continue
		}
		if p.match(TokSemicolon) {
			continue
		}
		startPos := p.pos
		s := p.parseStmt()
		if s >= 0 {
			p.arena.PushScratch(s)
		}
		if p.pos == startPos {
			p.arena.ParseErrors++
			p.advance()
		}
	}
	p.expect(TokRBrace)
	ls, lc := p.arena.CommitScratch(mark)
	body := p.arena.AddStmt(StmtNode{
		Kind:      StmtBlock,
		ExprA:     -1,
		ExprB:     -1,
		BodyA:     -1,
		BodyB:     -1,
		TypeNode:  -1,
		ListStart: ls,
		ListCount: lc,
	})
	return p.arena.AddStmt(StmtNode{
		Kind:     StmtLoop,
		ExprA:    -1,
		ExprB:    -1,
		BodyA:    body,
		BodyB:    contBlock,
		TypeNode: -1,
	})
}

func (p *Parser) parseSwitchStmt() int32 {
	p.expect(TokSwitch)
	sel := p.parseExpr(0)
	p.expect(TokLBrace)
	casesMark := p.arena.ScratchTop
	for p.cur().Kind != TokRBrace && p.cur().Kind != TokEOF {
		selsMark := p.arena.ScratchTop
		isDefault := false
		if p.match(TokCase) {
			for p.cur().Kind != TokColon && p.cur().Kind != TokLBrace && p.cur().Kind != TokEOF {
				if p.match(TokDefault) {
					isDefault = true
				} else {
					e := p.parseExpr(0)
					p.arena.PushScratch(e)
				}
				if !p.match(TokComma) {
					break
				}
			}
			p.match(TokColon)
		} else if p.match(TokDefault) {
			isDefault = true
			p.match(TokColon)
		} else {
			p.arena.ParseErrors++
			p.advance()
			continue
		}
		sls, slc := p.arena.CommitScratch(selsMark)
		body := p.parseBlock()
		var op TokenKind
		if isDefault {
			op = TokDefault
		} else {
			op = TokCase
		}
		cid := p.arena.AddStmt(StmtNode{
			Kind:      StmtCase,
			Op:        op,
			ExprA:     -1,
			ExprB:     -1,
			BodyA:     body,
			BodyB:     -1,
			ListStart: sls,
			ListCount: slc,
			TypeNode:  -1,
		})
		p.arena.PushScratch(cid)
	}
	p.expect(TokRBrace)
	cls, clc := p.arena.CommitScratch(casesMark)
	return p.arena.AddStmt(StmtNode{
		Kind:      StmtSwitch,
		ExprA:     sel,
		ExprB:     -1,
		BodyA:     -1,
		BodyB:     -1,
		ListStart: cls,
		ListCount: clc,
		TypeNode:  -1,
	})
}

func binaryPrecedence(k TokenKind) int {
	switch k {
	case TokOrOr:
		return 1
	case TokAndAnd:
		return 2
	case TokPipe:
		return 3
	case TokCaret:
		return 4
	case TokAmp:
		return 5
	case TokEqEq, TokBangEq:
		return 6
	case TokLt, TokLe, TokGt, TokGe:
		return 7
	case TokShl, TokShr:
		return 8
	case TokPlus, TokMinus:
		return 9
	case TokStar, TokSlash, TokPercent:
		return 10
	default:
		return 0
	}
}

func (p *Parser) parseExpr(minPrec int) int32 {
	lhs := p.parseUnary()
	for {
		op := p.cur().Kind
		prec := binaryPrecedence(op)
		if prec == 0 || prec < minPrec {
			break
		}
		p.advance()
		rhs := p.parseExpr(prec + 1)
		lhs = p.arena.AddExpr(ExprNode{
			Kind:     ExprBinary,
			Op:       op,
			LHS:      lhs,
			RHS:      rhs,
			TypeNode: -1,
		})
	}
	return lhs
}

func (p *Parser) parseUnary() int32 {
	k := p.cur().Kind
	if k == TokMinus || k == TokBang || k == TokTilde || k == TokStar || k == TokAmp {
		p.advance()
		operand := p.parseUnary()
		return p.arena.AddExpr(ExprNode{
			Kind:     ExprUnary,
			Op:       k,
			LHS:      operand,
			RHS:      -1,
			TypeNode: -1,
		})
	}
	return p.parsePostfix()
}

func (p *Parser) parseCallArgs() (int32, int32) {
	p.expect(TokLParen)
	var args [32]int32
	ac := 0
	for p.cur().Kind != TokRParen && p.cur().Kind != TokEOF {
		e := p.parseExpr(0)
		if ac < len(args) {
			args[ac] = e
			ac++
		}
		if !p.match(TokComma) {
			break
		}
	}
	p.expect(TokRParen)
	as := p.arena.ChildCount
	for k := 0; k < ac; k++ {
		p.arena.PushChild(args[k])
	}
	return as, p.arena.ChildCount - as
}

func (p *Parser) parsePostfix() int32 {
	expr := p.parsePrimary()
	for {
		switch p.cur().Kind {
		case TokLParen:
			as, ac := p.parseCallArgs()
			expr = p.arena.AddExpr(ExprNode{
				Kind:      ExprCall,
				LHS:       expr,
				RHS:       -1,
				TypeNode:  -1,
				ArgsStart: as,
				ArgsCount: ac,
			})
		case TokLBracket:
			p.advance()
			idx := p.parseExpr(0)
			p.expect(TokRBracket)
			expr = p.arena.AddExpr(ExprNode{
				Kind:     ExprIndex,
				LHS:      expr,
				RHS:      idx,
				TypeNode: -1,
			})
		case TokDot:
			p.advance()
			member := p.advance()
			expr = p.arena.AddExpr(ExprNode{
				Kind:      ExprMember,
				LHS:       expr,
				RHS:       -1,
				NameStart: member.Start,
				NameEnd:   member.End,
				TypeNode:  -1,
			})
		default:
			return expr
		}
	}
}

func (p *Parser) parsePrimary() int32 {
	tok := p.cur()
	switch tok.Kind {
	case TokIntLit:
		p.advance()
		return p.arena.AddExpr(ExprNode{Kind: ExprIntLit, UintVal: tok.UintVal, LHS: -1, RHS: -1, TypeNode: -1})
	case TokUintLit:
		p.advance()
		return p.arena.AddExpr(ExprNode{Kind: ExprUintLit, UintVal: tok.UintVal, LHS: -1, RHS: -1, TypeNode: -1})
	case TokFloatLit:
		p.advance()
		return p.arena.AddExpr(ExprNode{Kind: ExprFloatLit, FloatVal: tok.FloatVal, LHS: -1, RHS: -1, TypeNode: -1})
	case TokHalfLit:
		p.advance()
		return p.arena.AddExpr(ExprNode{Kind: ExprHalfLit, FloatVal: tok.FloatVal, LHS: -1, RHS: -1, TypeNode: -1})
	case TokTrue:
		p.advance()
		return p.arena.AddExpr(ExprNode{Kind: ExprBoolLit, UintVal: 1, LHS: -1, RHS: -1, TypeNode: -1})
	case TokFalse:
		p.advance()
		return p.arena.AddExpr(ExprNode{Kind: ExprBoolLit, UintVal: 0, LHS: -1, RHS: -1, TypeNode: -1})
	case TokLParen:
		p.advance()
		inner := p.parseExpr(0)
		p.expect(TokRParen)
		return p.arena.AddExpr(ExprNode{Kind: ExprParen, LHS: inner, RHS: -1, TypeNode: -1})
	case TokBitcast:
		// bitcast<T>(expr)
		p.advance()
		p.expect(TokTemplateStart)
		targetTy := p.parseType()
		p.expect(TokTemplateEnd)
		as, ac := p.parseCallArgs()
		return p.arena.AddExpr(ExprNode{
			Kind:      ExprTemplateCall,
			Op:        TokBitcast,
			NameStart: tok.Start,
			NameEnd:   tok.End,
			LHS:       -1,
			RHS:       -1,
			TypeNode:  targetTy,
			ArgsStart: as,
			ArgsCount: ac,
		})
	default:
		// Predeclared type constructor with or without template args (vec4<f32>(...), vec3f(...), array<f32, 4>(...))
		// or regular identifier (possibly followed by template args if type alias)
		if tok.Kind == TokIdent || tok.Kind.IsPredeclaredType() {
			if p.peek(1).Kind == TokTemplateStart {
				ty := p.parseType()
				var as, ac int32
				if p.cur().Kind == TokLParen {
					as, ac = p.parseCallArgs()
				}
				return p.arena.AddExpr(ExprNode{
					Kind:      ExprTemplateCall,
					Op:        tok.Kind,
					NameStart: tok.Start,
					NameEnd:   tok.End,
					LHS:       -1,
					RHS:       -1,
					TypeNode:  ty,
					ArgsStart: as,
					ArgsCount: ac,
				})
			}
			p.advance()
			return p.arena.AddExpr(ExprNode{
				Kind:      ExprIdent,
				Op:        tok.Kind,
				NameStart: tok.Start,
				NameEnd:   tok.End,
				LHS:       -1,
				RHS:       -1,
				TypeNode:  -1,
			})
		}
		p.arena.ParseErrors++
		p.advance()
		return p.arena.AddExpr(ExprNode{Kind: ExprInvalid, LHS: -1, RHS: -1, TypeNode: -1})
	}
}

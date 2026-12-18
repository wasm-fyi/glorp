package main

const MaxStack = 512

type ParseStats struct {
	Accepted    bool
	Expansions  uint32
	Matches     uint32
	SyntaxErrs  uint32
	MaxDepth    uint32
	DerivDigest uint64
}

type PredictiveDriver struct {
	Stack [MaxStack]uint16
}

func mix64(h, x uint64) uint64 {
	h ^= x
	h *= 0x100000001b3
	h ^= h >> 33
	h *= 0xff51afd7ed558ccd
	h ^= h >> 33
	return h
}

func (d *PredictiveDriver) Parse(g *LL1Grammar, ts *TokenStream) ParseStats {
	st := ParseStats{
		Accepted:    false,
		DerivDigest: 14695981039346656037,
	}

	sp := 0
	d.Stack[sp] = ntSym(NT_PROGRAM)
	sp++
	ip := 0
	steps := 0
	maxSteps := ts.Len*16 + 128

	for sp > 0 && ip < ts.Len && steps < maxSteps {
		steps++
		if uint32(sp) > st.MaxDepth {
			st.MaxDepth = uint32(sp)
		}
		top := d.Stack[sp-1]
		sp--
		tok := ts.Buf[ip]

		if isTerm(top) {
			if top == tok.Kind {
				st.Matches++
				st.DerivDigest = mix64(st.DerivDigest, (uint64(top)<<32)|uint64(uint32(tok.Val))^uint64(tok.Hash))
				ip++
			} else {
				// Terminal mismatch recovery: pop missing terminal
				st.SyntaxErrs++
				st.DerivDigest = mix64(st.DerivDigest, 0xE0010000|uint64(top))
			}
			continue
		}

		nt := top - MaxTerms
		prodID := g.Predict[nt][tok.Kind]
		if prodID >= 0 {
			p := &g.Prods[prodID]
			st.Expansions++
			st.DerivDigest = mix64(st.DerivDigest, uint64(prodID)+1)
			for k := int(p.RHSlen) - 1; k >= 0; k-- {
				if sp < MaxStack {
					d.Stack[sp] = p.RHS[k]
					sp++
				}
			}
		} else {
			// FOLLOW-set synchronization error recovery
			st.SyntaxErrs++
			st.DerivDigest = mix64(st.DerivDigest, 0xE0020000|(uint64(nt)<<8)|uint64(tok.Kind))
			followMask := g.Follow[nt] | (uint64(1) << T_EOF) | (uint64(1) << T_SEMI) | (uint64(1) << T_RBRACE)
			for ip < ts.Len && (followMask&(uint64(1)<<ts.Buf[ip].Kind)) == 0 && g.Predict[nt][ts.Buf[ip].Kind] < 0 {
				ip++
			}
			if ip < ts.Len && g.Predict[nt][ts.Buf[ip].Kind] >= 0 {
				// Re-push nt now that lookahead is synchronized in Predict[nt]
				if sp < MaxStack {
					d.Stack[sp] = top
					sp++
				}
			}
			// Otherwise NT is popped (synchronized via FOLLOW set)
		}
	}

	if sp == 0 && ip == ts.Len && st.SyntaxErrs == 0 {
		st.Accepted = true
	}
	return st
}

package main

import "math/bits"

const (
	MaxTerms    = 32
	MaxNonTerms = 24
	MaxProds    = 48
	MaxRHS      = 8

	SymEps uint16 = 0xFFFE
	SymEOF uint16 = 0
)

// Terminals (0 .. 25)
const (
	T_EOF uint16 = iota
	T_IDENT
	T_NUM
	T_LET
	T_FN
	T_IF
	T_ELSE
	T_RETURN
	T_LPAREN
	T_RPAREN
	T_LBRACE
	T_RBRACE
	T_COMMA
	T_SEMI
	T_ASSIGN
	T_PLUS
	T_MINUS
	T_STAR
	T_SLASH
	T_LT
	T_EQEQ
	T_BANG
	T_ERR
	NumTerms
)

// Nonterminals (offset by MaxTerms when stored as symbol IDs)
const (
	NT_PROGRAM uint16 = iota
	NT_STMTLIST
	NT_STMT
	NT_ELSEDRAFT
	NT_EXPR
	NT_EQEXPR
	NT_EQPRIME
	NT_RELEXPR
	NT_RELPRIME
	NT_ADDEXPR
	NT_ADDPRIME
	NT_MULEXPR
	NT_MULPRIME
	NT_UNARY
	NT_PRIMARY
	NT_POSTCALL
	NT_ARGLIST
	NT_ARGTAIL
	NT_PARAMLIST
	NT_PARAMTAIL
	NumNonTerms
)

func ntSym(nt uint16) uint16 {
	return MaxTerms + nt
}

func isTerm(sym uint16) bool {
	return sym < NumTerms
}

func isNonTerm(sym uint16) bool {
	return sym >= MaxTerms && sym < MaxTerms+NumNonTerms
}

type Production struct {
	LHS    uint16
	RHS    [MaxRHS]uint16
	RHSlen uint8
}

type LL1Grammar struct {
	Prods    [MaxProds]Production
	NumProds int

	Nullable [MaxNonTerms]bool
	First    [MaxNonTerms]uint64
	Follow   [MaxNonTerms]uint64
	Predict  [MaxNonTerms][MaxTerms]int16

	Conflicts int
}

func (g *LL1Grammar) addProd(lhs uint16, rhs ...uint16) {
	p := &g.Prods[g.NumProds]
	p.LHS = lhs
	p.RHSlen = uint8(len(rhs))
	for i := 0; i < len(rhs); i++ {
		p.RHS[i] = rhs[i]
	}
	g.NumProds++
}

func (g *LL1Grammar) InitAndSolve() bool {
	g.NumProds = 0
	g.Conflicts = 0
	for i := 0; i < MaxNonTerms; i++ {
		g.Nullable[i] = false
		g.First[i] = 0
		g.Follow[i] = 0
		for t := 0; t < MaxTerms; t++ {
			g.Predict[i][t] = -1
		}
	}

	// Left-factored, left-recursion-eliminated LL(1) expression & statement grammar
	g.addProd(NT_PROGRAM, ntSym(NT_STMTLIST), T_EOF)
	g.addProd(NT_STMTLIST, ntSym(NT_STMT), ntSym(NT_STMTLIST))
	g.addProd(NT_STMTLIST) // epsilon

	g.addProd(NT_STMT, T_LET, T_IDENT, T_ASSIGN, ntSym(NT_EXPR), T_SEMI)
	g.addProd(NT_STMT, T_FN, T_IDENT, T_LPAREN, ntSym(NT_PARAMLIST), T_RPAREN, T_LBRACE, ntSym(NT_STMTLIST), T_RBRACE)
	g.addProd(NT_STMT, T_IF, T_LPAREN, ntSym(NT_EXPR), T_RPAREN, T_LBRACE, ntSym(NT_STMTLIST), T_RBRACE, ntSym(NT_ELSEDRAFT))
	g.addProd(NT_STMT, T_RETURN, ntSym(NT_EXPR), T_SEMI)
	g.addProd(NT_STMT, T_IDENT, T_ASSIGN, ntSym(NT_EXPR), T_SEMI)

	g.addProd(NT_ELSEDRAFT, T_ELSE, T_LBRACE, ntSym(NT_STMTLIST), T_RBRACE)
	g.addProd(NT_ELSEDRAFT) // epsilon

	g.addProd(NT_EXPR, ntSym(NT_EQEXPR))
	g.addProd(NT_EQEXPR, ntSym(NT_RELEXPR), ntSym(NT_EQPRIME))
	g.addProd(NT_EQPRIME, T_EQEQ, ntSym(NT_RELEXPR), ntSym(NT_EQPRIME))
	g.addProd(NT_EQPRIME) // epsilon

	g.addProd(NT_RELEXPR, ntSym(NT_ADDEXPR), ntSym(NT_RELPRIME))
	g.addProd(NT_RELPRIME, T_LT, ntSym(NT_ADDEXPR), ntSym(NT_RELPRIME))
	g.addProd(NT_RELPRIME) // epsilon

	g.addProd(NT_ADDEXPR, ntSym(NT_MULEXPR), ntSym(NT_ADDPRIME))
	g.addProd(NT_ADDPRIME, T_PLUS, ntSym(NT_MULEXPR), ntSym(NT_ADDPRIME))
	g.addProd(NT_ADDPRIME, T_MINUS, ntSym(NT_MULEXPR), ntSym(NT_ADDPRIME))
	g.addProd(NT_ADDPRIME) // epsilon

	g.addProd(NT_MULEXPR, ntSym(NT_UNARY), ntSym(NT_MULPRIME))
	g.addProd(NT_MULPRIME, T_STAR, ntSym(NT_UNARY), ntSym(NT_MULPRIME))
	g.addProd(NT_MULPRIME, T_SLASH, ntSym(NT_UNARY), ntSym(NT_MULPRIME))
	g.addProd(NT_MULPRIME) // epsilon

	g.addProd(NT_UNARY, T_MINUS, ntSym(NT_UNARY))
	g.addProd(NT_UNARY, T_BANG, ntSym(NT_UNARY))
	g.addProd(NT_UNARY, ntSym(NT_PRIMARY))

	g.addProd(NT_PRIMARY, T_NUM)
	g.addProd(NT_PRIMARY, T_IDENT, ntSym(NT_POSTCALL))
	g.addProd(NT_PRIMARY, T_LPAREN, ntSym(NT_EXPR), T_RPAREN)

	g.addProd(NT_POSTCALL, T_LPAREN, ntSym(NT_ARGLIST), T_RPAREN)
	g.addProd(NT_POSTCALL) // epsilon

	g.addProd(NT_ARGLIST, ntSym(NT_EXPR), ntSym(NT_ARGTAIL))
	g.addProd(NT_ARGLIST) // epsilon
	g.addProd(NT_ARGTAIL, T_COMMA, ntSym(NT_EXPR), ntSym(NT_ARGTAIL))
	g.addProd(NT_ARGTAIL) // epsilon

	g.addProd(NT_PARAMLIST, T_IDENT, ntSym(NT_PARAMTAIL))
	g.addProd(NT_PARAMLIST) // epsilon
	g.addProd(NT_PARAMTAIL, T_COMMA, T_IDENT, ntSym(NT_PARAMTAIL))
	g.addProd(NT_PARAMTAIL) // epsilon

	// 1. Fixed-point FIRST & Nullable solver
	changed := true
	for changed {
		changed = false
		for i := 0; i < g.NumProds; i++ {
			p := &g.Prods[i]
			allNull := true
			for k := 0; k < int(p.RHSlen); k++ {
				sym := p.RHS[k]
				if isTerm(sym) {
					bit := uint64(1) << sym
					if (g.First[p.LHS] & bit) == 0 {
						g.First[p.LHS] |= bit
						changed = true
					}
					allNull = false
					break
				}
				nt := sym - MaxTerms
				before := g.First[p.LHS]
				g.First[p.LHS] |= g.First[nt]
				if g.First[p.LHS] != before {
					changed = true
				}
				if !g.Nullable[nt] {
					allNull = false
					break
				}
			}
			if allNull && !g.Nullable[p.LHS] {
				g.Nullable[p.LHS] = true
				changed = true
			}
		}
	}

	// 2. Fixed-point FOLLOW solver
	g.Follow[NT_PROGRAM] |= uint64(1) << T_EOF
	changed = true
	for changed {
		changed = false
		for i := 0; i < g.NumProds; i++ {
			p := &g.Prods[i]
			trailer := g.Follow[p.LHS]
			for k := int(p.RHSlen) - 1; k >= 0; k-- {
				sym := p.RHS[k]
				if isTerm(sym) {
					trailer = uint64(1) << sym
				} else {
					nt := sym - MaxTerms
					before := g.Follow[nt]
					g.Follow[nt] |= trailer
					if g.Follow[nt] != before {
						changed = true
					}
					if g.Nullable[nt] {
						trailer |= g.First[nt]
					} else {
						trailer = g.First[nt]
					}
				}
			}
		}
	}

	// 3. Construct LL(1) predict table
	for i := 0; i < g.NumProds; i++ {
		p := &g.Prods[i]
		firstAlpha := uint64(0)
		alphaNull := true
		for k := 0; k < int(p.RHSlen); k++ {
			sym := p.RHS[k]
			if isTerm(sym) {
				firstAlpha |= uint64(1) << sym
				alphaNull = false
				break
			}
			nt := sym - MaxTerms
			firstAlpha |= g.First[nt]
			if !g.Nullable[nt] {
				alphaNull = false
				break
			}
		}
		predictSet := firstAlpha
		if alphaNull {
			predictSet |= g.Follow[p.LHS]
		}
		mask := predictSet
		for mask != 0 {
			t := bits.TrailingZeros64(mask)
			mask &= mask - 1
			if g.Predict[p.LHS][t] != -1 {
				g.Conflicts++
			} else {
				g.Predict[p.LHS][t] = int16(i)
			}
		}
	}
	return g.Conflicts == 0
}

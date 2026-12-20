{.push checks: off.}

# Typed arithmetic + statement CFG for LALR(1) automaton construction and parsing.

const
  NUM_TERMS* = 29
  NUM_NONTERMS* = 16
  NUM_SYMBOLS* = NUM_TERMS + NUM_NONTERMS
  MAX_RHS* = 8
  MAX_PRODS* = 48

  # Terminal IDs (0 .. 28)
  T_EOF*     = 0'u16
  T_IDENT*   = 1'u16
  T_INT*     = 2'u16
  T_LET*     = 3'u16
  T_IF*      = 4'u16
  T_ELSE*    = 5'u16
  T_WHILE*   = 6'u16
  T_TY_INT*  = 7'u16
  T_TY_BOOL* = 8'u16
  T_TRUE*    = 9'u16
  T_FALSE*   = 10'u16
  T_LPAREN*  = 11'u16
  T_RPAREN*  = 12'u16
  T_LBRACE*  = 13'u16
  T_RBRACE*  = 14'u16
  T_COLON*   = 15'u16
  T_SEMI*    = 16'u16
  T_EQ*      = 17'u16
  T_PLUS*    = 18'u16
  T_MINUS*   = 19'u16
  T_STAR*    = 20'u16
  T_SLASH*   = 21'u16
  T_PERCENT* = 22'u16
  T_LT*      = 23'u16
  T_EQEQ*    = 24'u16
  T_ANDAND*  = 25'u16
  T_OROR*    = 26'u16
  T_BANG*    = 27'u16
  T_ERROR*   = 28'u16

  # Nonterminal IDs (offset by NUM_TERMS when stored as symbol)
  NT_AUG*      = 0'u16  # S' -> Program
  NT_PROGRAM*  = 1'u16
  NT_STMTLIST* = 2'u16
  NT_STMT*     = 3'u16
  NT_DECL*     = 4'u16
  NT_ASSIGN*   = 5'u16
  NT_BLOCK*    = 6'u16
  NT_TYPE*     = 7'u16
  NT_EXPR*     = 8'u16
  NT_OREXPR*   = 9'u16
  NT_ANDEXPR*  = 10'u16
  NT_EQEXPR*   = 11'u16
  NT_RELEXPR*  = 12'u16
  NT_ADDEXPR*  = 13'u16
  NT_MULEXPR*  = 14'u16
  NT_PRIMARY*  = 15'u16

  SYM_EMPTY* = 0xFFFF'u16

proc ntSym*(nt: uint16): uint16 {.inline.} =
  uint16(NUM_TERMS) + nt

proc isTerm*(sym: uint16): bool {.inline.} =
  sym < uint16(NUM_TERMS)

proc isNonTerm*(sym: uint16): bool {.inline.} =
  sym >= uint16(NUM_TERMS) and sym < uint16(NUM_SYMBOLS)

type
  Production* = object
    lhs*: uint16 # nonterminal index 0 ..< NUM_NONTERMS
    rhsLen*: uint8
    rhs*: array[MAX_RHS, uint16]

var
  gProds*: array[MAX_PRODS, Production]
  gNumProds*: int32 = 0

proc addProd(lhs: uint16, rhs: openArray[uint16]) =
  let idx = gNumProds
  gNumProds += 1
  gProds[idx].lhs = lhs
  gProds[idx].rhsLen = uint8(rhs.len)
  for i in 0 ..< MAX_RHS:
    if i < rhs.len:
      gProds[idx].rhs[i] = rhs[i]
    else:
      gProds[idx].rhs[i] = SYM_EMPTY

proc initGrammar*() =
  gNumProds = 0
  # 0: S' -> Program
  addProd(NT_AUG, [ntSym(NT_PROGRAM)])
  # 1: Program -> StmtList
  addProd(NT_PROGRAM, [ntSym(NT_STMTLIST)])
  # 2: StmtList -> StmtList Stmt
  addProd(NT_STMTLIST, [ntSym(NT_STMTLIST), ntSym(NT_STMT)])
  # 3: StmtList -> epsilon
  addProd(NT_STMTLIST, [])
  # 4: Stmt -> DeclStmt
  addProd(NT_STMT, [ntSym(NT_DECL)])
  # 5: Stmt -> AssignStmt
  addProd(NT_STMT, [ntSym(NT_ASSIGN)])
  # 6: Stmt -> if ( Expr ) Stmt
  addProd(NT_STMT, [T_IF, T_LPAREN, ntSym(NT_EXPR), T_RPAREN, ntSym(NT_STMT)])
  # 7: Stmt -> if ( Expr ) Stmt else Stmt
  addProd(NT_STMT, [T_IF, T_LPAREN, ntSym(NT_EXPR), T_RPAREN, ntSym(NT_STMT), T_ELSE, ntSym(NT_STMT)])
  # 8: Stmt -> while ( Expr ) Stmt
  addProd(NT_STMT, [T_WHILE, T_LPAREN, ntSym(NT_EXPR), T_RPAREN, ntSym(NT_STMT)])
  # 9: Stmt -> Block
  addProd(NT_STMT, [ntSym(NT_BLOCK)])
  # 10: Stmt -> error ;
  addProd(NT_STMT, [T_ERROR, T_SEMI])
  # 11: DeclStmt -> let ident : Type = Expr ;
  addProd(NT_DECL, [T_LET, T_IDENT, T_COLON, ntSym(NT_TYPE), T_EQ, ntSym(NT_EXPR), T_SEMI])
  # 12: AssignStmt -> ident = Expr ;
  addProd(NT_ASSIGN, [T_IDENT, T_EQ, ntSym(NT_EXPR), T_SEMI])
  # 13: Block -> { StmtList }
  addProd(NT_BLOCK, [T_LBRACE, ntSym(NT_STMTLIST), T_RBRACE])
  # 14: Type -> int
  addProd(NT_TYPE, [T_TY_INT])
  # 15: Type -> bool
  addProd(NT_TYPE, [T_TY_BOOL])
  # 16: Expr -> OrExpr
  addProd(NT_EXPR, [ntSym(NT_OREXPR)])
  # 17: OrExpr -> OrExpr || AndExpr
  addProd(NT_OREXPR, [ntSym(NT_OREXPR), T_OROR, ntSym(NT_ANDEXPR)])
  # 18: OrExpr -> AndExpr
  addProd(NT_OREXPR, [ntSym(NT_ANDEXPR)])
  # 19: AndExpr -> AndExpr && EqExpr
  addProd(NT_ANDEXPR, [ntSym(NT_ANDEXPR), T_ANDAND, ntSym(NT_EQEXPR)])
  # 20: AndExpr -> EqExpr
  addProd(NT_ANDEXPR, [ntSym(NT_EQEXPR)])
  # 21: EqExpr -> EqExpr == RelExpr
  addProd(NT_EQEXPR, [ntSym(NT_EQEXPR), T_EQEQ, ntSym(NT_RELEXPR)])
  # 22: EqExpr -> RelExpr
  addProd(NT_EQEXPR, [ntSym(NT_RELEXPR)])
  # 23: RelExpr -> RelExpr < AddExpr
  addProd(NT_RELEXPR, [ntSym(NT_RELEXPR), T_LT, ntSym(NT_ADDEXPR)])
  # 24: RelExpr -> AddExpr
  addProd(NT_RELEXPR, [ntSym(NT_ADDEXPR)])
  # 25: AddExpr -> AddExpr + MulExpr
  addProd(NT_ADDEXPR, [ntSym(NT_ADDEXPR), T_PLUS, ntSym(NT_MULEXPR)])
  # 26: AddExpr -> AddExpr - MulExpr
  addProd(NT_ADDEXPR, [ntSym(NT_ADDEXPR), T_MINUS, ntSym(NT_MULEXPR)])
  # 27: AddExpr -> MulExpr
  addProd(NT_ADDEXPR, [ntSym(NT_MULEXPR)])
  # 28: MulExpr -> MulExpr * Primary
  addProd(NT_MULEXPR, [ntSym(NT_MULEXPR), T_STAR, ntSym(NT_PRIMARY)])
  # 29: MulExpr -> MulExpr / Primary
  addProd(NT_MULEXPR, [ntSym(NT_MULEXPR), T_SLASH, ntSym(NT_PRIMARY)])
  # 30: MulExpr -> MulExpr % Primary
  addProd(NT_MULEXPR, [ntSym(NT_MULEXPR), T_PERCENT, ntSym(NT_PRIMARY)])
  # 31: MulExpr -> Primary
  addProd(NT_MULEXPR, [ntSym(NT_PRIMARY)])
  # 32: Primary -> - Primary
  addProd(NT_PRIMARY, [T_MINUS, ntSym(NT_PRIMARY)])
  # 33: Primary -> ! Primary
  addProd(NT_PRIMARY, [T_BANG, ntSym(NT_PRIMARY)])
  # 34: Primary -> ( Expr )
  addProd(NT_PRIMARY, [T_LPAREN, ntSym(NT_EXPR), T_RPAREN])
  # 35: Primary -> ident
  addProd(NT_PRIMARY, [T_IDENT])
  # 36: Primary -> int_lit
  addProd(NT_PRIMARY, [T_INT])
  # 37: Primary -> true
  addProd(NT_PRIMARY, [T_TRUE])
  # 38: Primary -> false
  addProd(NT_PRIMARY, [T_FALSE])

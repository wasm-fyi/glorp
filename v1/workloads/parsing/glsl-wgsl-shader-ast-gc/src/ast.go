package main

const (
	MaxTypes    = 2048
	MaxAttrs    = 1024
	MaxFields   = 1024
	MaxParams   = 1024
	MaxExprs    = 8192
	MaxStmts    = 4096
	MaxDecls    = 512
	MaxChildren = 16384
)

type TypeId uint16

const (
	TypeUnknown TypeId = iota
	TypeVoid
	TypeBool
	TypeI32
	TypeU32
	TypeF32
	TypeF16
	TypeAbstractInt
	TypeAbstractFloat
	TypeVec2F32
	TypeVec3F32
	TypeVec4F32
	TypeVec2F16
	TypeVec3F16
	TypeVec4F16
	TypeVec2I32
	TypeVec3I32
	TypeVec4I32
	TypeVec2U32
	TypeVec3U32
	TypeVec4U32
	TypeVec2Bool
	TypeVec3Bool
	TypeVec4Bool
	TypeMat2x2F32
	TypeMat2x3F32
	TypeMat2x4F32
	TypeMat3x2F32
	TypeMat3x3F32
	TypeMat3x4F32
	TypeMat4x2F32
	TypeMat4x3F32
	TypeMat4x4F32
	TypeMat2x2F16
	TypeMat3x3F16
	TypeMat4x4F16
	TypeSampler
	TypeSamplerComparison
	TypeTexture1D
	TypeTexture2D
	TypeTexture2DArray
	TypeTexture3D
	TypeTextureCube
	TypeTextureCubeArray
	TypeTextureStorage2D
	TypeTextureDepth2D
	TypeTextureDepthCube
	TypeAtomicU32
	TypeAtomicI32
	TypeDynamicStart // Dynamic types (arrays, structs, ptrs) start here
)

type AttrKind uint8

const (
	AttrUnknown AttrKind = iota
	AttrVertex
	AttrFragment
	AttrCompute
	AttrWorkgroupSize
	AttrGroup
	AttrBinding
	AttrLocation
	AttrBuiltin
	AttrInterpolate
	AttrAlign
	AttrSize
	AttrInvariant
	AttrMustUse
	AttrId
	AttrConst
)

type AttrNode struct {
	Kind       AttrKind
	NameStart  uint32
	NameEnd    uint32
	ArgsStart  int32 // index into Arena.Children (ExprId)
	ArgsCount  int32
	IdentStart uint32 // for @builtin(position), @interpolate(flat)
	IdentEnd   uint32
}

type TypeNode struct {
	NameStart     uint32
	NameEnd       uint32
	BaseKind      TokenKind
	TmplArgsStart int32 // index into Arena.Children (TypeId or ExprId encoded)
	TmplArgsCount int32
	ArrayLenExpr  int32 // >=0 if array<T, N>
	AddrSpace     TokenKind
	AccessMode    TokenKind
	Resolved      TypeId
}

type FieldNode struct {
	NameStart  uint32
	NameEnd    uint32
	TypeNode   int32
	AttrsStart int32
	AttrsCount int32
	ByteOffset uint32
	ByteSize   uint32
	ByteAlign  uint32
}

type ParamNode struct {
	NameStart  uint32
	NameEnd    uint32
	TypeNode   int32
	AttrsStart int32
	AttrsCount int32
}

type ExprKind uint8

const (
	ExprInvalid ExprKind = iota
	ExprIntLit
	ExprUintLit
	ExprFloatLit
	ExprHalfLit
	ExprBoolLit
	ExprIdent
	ExprBinary
	ExprUnary
	ExprCall
	ExprTemplateCall // vec4<f32>(...), array<f32, 4>(...), bitcast<u32>(...)
	ExprIndex
	ExprMember
	ExprParen
)

type ExprNode struct {
	Kind          ExprKind
	Op            TokenKind
	NameStart     uint32
	NameEnd       uint32
	UintVal       uint64
	FloatVal      float64
	LHS           int32
	RHS           int32
	TypeNode      int32 // for ExprTemplateCall
	ArgsStart     int32 // into Children
	ArgsCount     int32
	InferredType  TypeId
	SwizzleLen    uint8
	IsConstFolded bool
}

type StmtKind uint8

const (
	StmtInvalid StmtKind = iota
	StmtBlock
	StmtVar
	StmtLet
	StmtConst
	StmtReturn
	StmtIf
	StmtFor
	StmtWhile
	StmtLoop
	StmtSwitch
	StmtCase
	StmtAssign
	StmtIncDec
	StmtExpr
	StmtPhony
	StmtBreak
	StmtBreakIf
	StmtContinue
	StmtDiscard
)

type StmtNode struct {
	Kind       StmtKind
	Op         TokenKind // assign op, ++/--, var/let/const
	NameStart  uint32
	NameEnd    uint32
	TypeNode   int32 // -1 if inferred
	ExprA      int32 // init / cond / lhs / return expr / switch selector
	ExprB      int32 // rhs
	BodyA      int32 // then-block / loop-body / init-stmt
	BodyB      int32 // else-stmt / continuing-block / update-stmt
	ListStart  int32 // children: stmts in block, cases in switch, selectors in case
	ListCount  int32
	AddrSpace  TokenKind
	AccessMode TokenKind
}

type DeclKind uint8

const (
	DeclInvalid DeclKind = iota
	DeclEnable
	DeclRequires
	DeclDiagnostic
	DeclConstAssert
	DeclAlias
	DeclStruct
	DeclGlobalVar
	DeclGlobalConst
	DeclOverride
	DeclFunc
)

type DeclNode struct {
	Kind          DeclKind
	NameStart     uint32
	NameEnd       uint32
	AttrsStart    int32
	AttrsCount    int32
	RetAttrsStart int32
	RetAttrsCount int32
	TypeNode      int32 // return type / var type / alias target
	InitExpr      int32 // initializer / const_assert expr
	BodyStmt      int32 // function body block
	ListStart     int32 // struct fields or fn params
	ListCount     int32
	AddrSpace     TokenKind
	AccessMode    TokenKind
	StructSize    uint32
	StructAlign   uint32
	StructTypeId  TypeId
}

type AstArena struct {
	Types       [MaxTypes]TypeNode
	TypeCount   int32
	Attrs       [MaxAttrs]AttrNode
	AttrCount   int32
	Fields      [MaxFields]FieldNode
	FieldCount  int32
	Params      [MaxParams]ParamNode
	ParamCount  int32
	Exprs       [MaxExprs]ExprNode
	ExprCount   int32
	Stmts       [MaxStmts]StmtNode
	StmtCount   int32
	Decls       [MaxDecls]DeclNode
	DeclCount   int32
	Children    [MaxChildren]int32
	ChildCount  int32
	Scratch     [4096]int32
	ScratchTop  int32
	ParseErrors uint32
}

var gArena AstArena

func (a *AstArena) Reset() {
	a.TypeCount = 0
	a.AttrCount = 0
	a.FieldCount = 0
	a.ParamCount = 0
	a.ExprCount = 0
	a.StmtCount = 0
	a.DeclCount = 0
	a.ChildCount = 0
	a.ScratchTop = 0
	a.ParseErrors = 0
}

func (a *AstArena) AddType(n TypeNode) int32 {
	if a.TypeCount >= MaxTypes {
		return -1
	}
	id := a.TypeCount
	a.Types[id] = n
	a.TypeCount++
	return id
}

func (a *AstArena) AddAttr(n AttrNode) int32 {
	if a.AttrCount >= MaxAttrs {
		return -1
	}
	id := a.AttrCount
	a.Attrs[id] = n
	a.AttrCount++
	return id
}

func (a *AstArena) AddField(n FieldNode) int32 {
	if a.FieldCount >= MaxFields {
		return -1
	}
	id := a.FieldCount
	a.Fields[id] = n
	a.FieldCount++
	return id
}

func (a *AstArena) AddParam(n ParamNode) int32 {
	if a.ParamCount >= MaxParams {
		return -1
	}
	id := a.ParamCount
	a.Params[id] = n
	a.ParamCount++
	return id
}

func (a *AstArena) AddExpr(n ExprNode) int32 {
	if a.ExprCount >= MaxExprs {
		return -1
	}
	id := a.ExprCount
	a.Exprs[id] = n
	a.ExprCount++
	return id
}

func (a *AstArena) AddStmt(n StmtNode) int32 {
	if a.StmtCount >= MaxStmts {
		return -1
	}
	id := a.StmtCount
	a.Stmts[id] = n
	a.StmtCount++
	return id
}

func (a *AstArena) AddDecl(n DeclNode) int32 {
	if a.DeclCount >= MaxDecls {
		return -1
	}
	id := a.DeclCount
	a.Decls[id] = n
	a.DeclCount++
	return id
}

func (a *AstArena) PushChild(v int32) {
	if a.ChildCount < MaxChildren {
		a.Children[a.ChildCount] = v
		a.ChildCount++
	}
}

func (a *AstArena) PushScratch(v int32) {
	if a.ScratchTop < int32(len(a.Scratch)) {
		a.Scratch[a.ScratchTop] = v
		a.ScratchTop++
	}
}

func (a *AstArena) CommitScratch(mark int32) (int32, int32) {
	start := a.ChildCount
	for i := mark; i < a.ScratchTop; i++ {
		a.PushChild(a.Scratch[i])
	}
	a.ScratchTop = mark
	return start, a.ChildCount - start
}

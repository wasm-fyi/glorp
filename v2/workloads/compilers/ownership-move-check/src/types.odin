package main

MAX_LOCALS :: 16
MAX_FIELDS :: 16
MAX_BLOCKS :: 28
MAX_STMTS :: 16
MAX_DROP_FLAGS :: 64
MAX_DROP_OPS :: 256

InitState :: enum u8 {
	Uninit    = 0,
	Init      = 1,
	Moved     = 2,
	MaybeInit = 3,
}

TypeKind :: enum u8 {
	CopyScalar  = 0,
	OwnedHandle = 1,
	StructType  = 2,
}

LocalDecl :: struct {
	kind:          TypeKind,
	field_count:   u8,
	copy_mask:     u16, // bit f == 1 if field f is Copy
	has_drop_mask: u16, // bit f == 1 if field f owns a resource needing Drop
}

Place :: struct {
	local:       u8,
	field_start: u8,
	field_len:   u8,
}

StmtKind :: enum u8 {
	StorageLive = 0,
	StorageDead = 1,
	AssignInit  = 2, // initializes all fields in dst
	AssignCopy  = 3, // reads src (must be Init) and initializes dst
	MovePlace   = 4, // moves non-Copy fields from src (sets src Moved) to dst (sets dst Init)
	ReinitField = 5, // reinitializes specific field range in dst
	UsePlace    = 6, // reads src (requires all fields in src to be Init)
	DropLocal   = 7, // explicit drop of local
}

Stmt :: struct {
	kind: StmtKind,
	dst:  Place,
	src:  Place,
	tag:  u16,
}

TermKind :: enum u8 {
	Return = 0,
	Goto   = 1,
	Branch = 2,
}

Block :: struct {
	stmts:      [MAX_STMTS]Stmt,
	stmt_count: u8,
	term:       TermKind,
	succ0:      i8,
	succ1:      i8,
}

MirFunc :: struct {
	locals:      [MAX_LOCALS]LocalDecl,
	local_count: u8,
	blocks:      [MAX_BLOCKS]Block,
	block_count: u8,
	entry:       u8,
}

MoveErrorKind :: enum u8 {
	None             = 0,
	UseAfterMove     = 1,
	UseUninit        = 2,
	UseMaybeInit     = 3,
	PartialMoveRead  = 4,
	MoveFromMoved    = 5,
	MoveFromUninit   = 6,
	MoveFromMaybe    = 7,
}

ErrorRecord :: struct {
	block: u8,
	stmt:  u8,
	local: u8,
	field: u8,
	kind:  MoveErrorKind,
}

DropOpKind :: enum u8 {
	StaticDrop = 0,
	ElidedDrop = 1,
	CondDrop   = 2,
	SetFlag    = 3,
}

DropOp :: struct {
	kind:       DropOpKind,
	block:      u8,
	stmt:       u8,
	local:      u8,
	field_mask: u16,
	flag_id:    u16,
	flag_val:   u8,
}

DropFlagMeta :: struct {
	local:      u8,
	field_mask: u16,
	init_val:   u8,
}

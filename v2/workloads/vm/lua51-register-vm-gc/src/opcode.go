package main

// Authentic Lua 5.1 32-bit register-based bytecode instruction encoding (lopcodes.h).
//
// 32-bit instruction layouts:
//   iABC : [ B:9 | C:9 | A:8 | OP:6 ]
//   iABx : [   Bx:18   | A:8 | OP:6 ]
//   iAsBx: [  sBx:18   | A:8 | OP:6 ]   (excess-K bias = 131071)

const (
	OP_MOVE      uint32 = 0
	OP_LOADK     uint32 = 1
	OP_LOADBOOL  uint32 = 2
	OP_LOADNIL   uint32 = 3
	OP_GETUPVAL  uint32 = 4
	OP_GETGLOBAL uint32 = 5
	OP_GETTABLE  uint32 = 6
	OP_SETGLOBAL uint32 = 7
	OP_SETUPVAL  uint32 = 8
	OP_SETTABLE  uint32 = 9
	OP_NEWTABLE  uint32 = 10
	OP_SELF      uint32 = 11
	OP_ADD       uint32 = 12
	OP_SUB       uint32 = 13
	OP_MUL       uint32 = 14
	OP_DIV       uint32 = 15
	OP_MOD       uint32 = 16
	OP_POW       uint32 = 17
	OP_UNM       uint32 = 18
	OP_NOT       uint32 = 19
	OP_LEN       uint32 = 20
	OP_CONCAT    uint32 = 21
	OP_JMP       uint32 = 22
	OP_EQ        uint32 = 23
	OP_LT        uint32 = 24
	OP_LE        uint32 = 25
	OP_TEST      uint32 = 26
	OP_TESTSET   uint32 = 27
	OP_CALL      uint32 = 28
	OP_TAILCALL  uint32 = 29
	OP_RETURN    uint32 = 30
	OP_FORLOOP   uint32 = 31
	OP_FORPREP   uint32 = 32
	OP_TFORLOOP  uint32 = 33
	OP_SETLIST   uint32 = 34
	OP_CLOSE     uint32 = 35
	OP_CLOSURE   uint32 = 36
	OP_VARARG    uint32 = 37
)

const (
	POS_OP  = 0
	POS_A   = 6
	POS_C   = 14
	POS_B   = 23
	POS_Bx  = 14
	MAXARG_Bx  = (1 << 18) - 1
	MAXARG_sBx = MAXARG_Bx >> 1 // 131071
	BITRK      = 1 << 8         // 256
)

func iABC(op uint32, a, b, c int) uint32 {
	return (op & 0x3f) | ((uint32(a) & 0xff) << POS_A) | ((uint32(c) & 0x1ff) << POS_C) | ((uint32(b) & 0x1ff) << POS_B)
}

func iABx(op uint32, a, bx int) uint32 {
	return (op & 0x3f) | ((uint32(a) & 0xff) << POS_A) | ((uint32(bx) & 0x3ffff) << POS_Bx)
}

func iAsBx(op uint32, a, sbx int) uint32 {
	return iABx(op, a, sbx+MAXARG_sBx)
}

func getOp(ins uint32) uint32 { return ins & 0x3f }
func getA(ins uint32) int     { return int((ins >> POS_A) & 0xff) }
func getB(ins uint32) int     { return int((ins >> POS_B) & 0x1ff) }
func getC(ins uint32) int     { return int((ins >> POS_C) & 0x1ff) }
func getBx(ins uint32) int    { return int((ins >> POS_Bx) & 0x3ffff) }
func getSBx(ins uint32) int   { return getBx(ins) - MAXARG_sBx }
func rkK(k int) int           { return k | BITRK }
func isK(x int) bool          { return (x & BITRK) != 0 }
func indexK(x int) int        { return x &^ BITRK }

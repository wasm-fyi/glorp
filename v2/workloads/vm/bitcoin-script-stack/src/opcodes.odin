package main

OP_0                   :: 0x00
OP_PUSHDATA1           :: 0x4c
OP_PUSHDATA2           :: 0x4d
OP_PUSHDATA4           :: 0x4e
OP_1NEGATE             :: 0x4f
OP_RESERVED            :: 0x50
OP_1                   :: 0x51
OP_16                  :: 0x60

// Flow control
OP_NOP                 :: 0x61
OP_VER                 :: 0x62
OP_IF                  :: 0x63
OP_NOTIF               :: 0x64
OP_VERIF               :: 0x65
OP_VERNOTIF            :: 0x66
OP_ELSE                :: 0x67
OP_ENDIF               :: 0x68
OP_VERIFY              :: 0x69
OP_RETURN              :: 0x6a

// Stack & altstack
OP_TOALTSTACK          :: 0x6b
OP_FROMALTSTACK        :: 0x6c
OP_2DROP               :: 0x6d
OP_2DUP                :: 0x6e
OP_3DUP                :: 0x6f
OP_2OVER               :: 0x70
OP_2ROT                :: 0x71
OP_2SWAP               :: 0x72
OP_IFDUP               :: 0x73
OP_DEPTH               :: 0x74
OP_DROP                :: 0x75
OP_DUP                 :: 0x76
OP_NIP                 :: 0x77
OP_OVER                :: 0x78
OP_PICK                :: 0x79
OP_ROLL                :: 0x7a
OP_ROT                 :: 0x7b
OP_SWAP                :: 0x7c
OP_TUCK                :: 0x7d

// Splice (disabled)
OP_CAT                 :: 0x7e
OP_SUBSTR              :: 0x7f
OP_LEFT                :: 0x80
OP_RIGHT               :: 0x81
OP_SIZE                :: 0x82

// Bitwise (disabled except EQUAL / EQUALVERIFY)
OP_INVERT              :: 0x83
OP_AND                 :: 0x84
OP_OR                  :: 0x85
OP_XOR                 :: 0x86
OP_EQUAL               :: 0x87
OP_EQUALVERIFY         :: 0x88

// Arithmetic
OP_1ADD                :: 0x8b
OP_1SUB                :: 0x8c
OP_2MUL                :: 0x8d // disabled
OP_2DIV                :: 0x8e // disabled
OP_NEGATE              :: 0x8f
OP_ABS                 :: 0x90
OP_NOT                 :: 0x91
OP_0NOTEQUAL           :: 0x92
OP_ADD                 :: 0x93
OP_SUB                 :: 0x94
OP_MUL                 :: 0x95 // disabled
OP_DIV                 :: 0x96 // disabled
OP_MOD                 :: 0x97 // disabled
OP_LSHIFT              :: 0x98 // disabled
OP_RSHIFT              :: 0x99 // disabled
OP_BOOLAND             :: 0x9a
OP_BOOLOR              :: 0x9b
OP_NUMEQUAL            :: 0x9c
OP_NUMEQUALVERIFY      :: 0x9d
OP_NUMNOTEQUAL         :: 0x9e
OP_LESSTHAN            :: 0x9f
OP_GREATERTHAN         :: 0xa0
OP_LESSTHANOREQUAL     :: 0xa1
OP_GREATERTHANOREQUAL  :: 0xa2
OP_MIN                 :: 0xa3
OP_MAX                 :: 0xa4
OP_WITHIN              :: 0xa5

// Crypto & Locktime & Tapscript
OP_RIPEMD160           :: 0xa6
OP_SHA1                :: 0xa7
OP_SHA256              :: 0xa8
OP_HASH160             :: 0xa9
OP_HASH256             :: 0xaa
OP_CHECKSIG            :: 0xac
OP_CHECKSIGVERIFY      :: 0xad
OP_CHECKLOCKTIMEVERIFY :: 0xb1
OP_CHECKSEQUENCEVERIFY :: 0xb2
OP_CHECKSIGADD         :: 0xba

ScriptError :: enum u8 {
	OK = 0,
	EVAL_FALSE,
	OP_RETURN_HIT,
	STACK_OVERFLOW,
	STACK_UNDERFLOW,
	ALTSTACK_UNDERFLOW,
	UNBALANCED_CONDITIONAL,
	DISABLED_OPCODE,
	RESERVED_OPCODE,
	INVALID_PUSH,
	MINIMALDATA,
	SCRIPTNUM_OVERFLOW,
	VERIFY_FAILED,
	NEGATIVE_LOCKTIME,
	UNSATISFIED_LOCKTIME,
	SIG_FAILED,
	CLEANSTACK,
	BAD_OPCODE,
}

is_disabled_opcode :: proc "contextless" (op: u8) -> bool {
	switch op {
	case OP_CAT, OP_SUBSTR, OP_LEFT, OP_RIGHT,
	     OP_INVERT, OP_AND, OP_OR, OP_XOR,
	     OP_2MUL, OP_2DIV, OP_MUL, OP_DIV, OP_MOD, OP_LSHIFT, OP_RSHIFT:
		return true
	}
	return false
}

// Enforce BIP62/Tapscript minimal push rule
check_minimal_push :: proc "contextless" (op: u8, data: []u8) -> bool {
	n := len(data)
	if n == 0 {
		return op == OP_0
	}
	if n == 1 && data[0] >= 1 && data[0] <= 16 {
		return op == (OP_1 + data[0] - 1)
	}
	if n == 1 && data[0] == 0x81 {
		return op == OP_1NEGATE
	}
	if n <= 75 {
		return op == u8(n)
	}
	if n <= 255 {
		return op == OP_PUSHDATA1
	}
	if n <= 65535 {
		return op == OP_PUSHDATA2
	}
	return op == OP_PUSHDATA4
}

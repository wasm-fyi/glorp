package main

// Jackson Smile Format Constants (v1.0 Specification)
SMILE_HEADER_0 :: u8(':')
SMILE_HEADER_1 :: u8(')')
SMILE_HEADER_2 :: u8('\n')

SMILE_VERSION_0 :: u8(0x00)
SMILE_FLAG_SHARED_NAMES  :: u8(0x01)
SMILE_FLAG_SHARED_VALUES :: u8(0x02)
SMILE_FLAG_RAW_BINARY    :: u8(0x04)

// Value mode tokens
TOKEN_MISC_EMPTY_STRING :: u8(0x20)
TOKEN_LITERAL_NULL      :: u8(0x21)
TOKEN_LITERAL_FALSE     :: u8(0x22)
TOKEN_LITERAL_TRUE      :: u8(0x23)
TOKEN_INT_32            :: u8(0x24)
TOKEN_INT_64            :: u8(0x25)
TOKEN_BIG_INTEGER       :: u8(0x26)
TOKEN_FLOAT_32          :: u8(0x28)
TOKEN_FLOAT_64          :: u8(0x29)
TOKEN_BIG_DECIMAL       :: u8(0x2A)

TOKEN_PREFIX_TINY_ASCII   :: u8(0x40) // 0x40..0x5F: len 1..32
TOKEN_PREFIX_SMALL_ASCII  :: u8(0x60) // 0x60..0x7F: len 33..64
TOKEN_PREFIX_TINY_UNICODE :: u8(0x80) // 0x80..0x9F: len 2..33
TOKEN_PREFIX_SMALL_UNICODE:: u8(0xA0) // 0xA0..0xBF: len 34..65
TOKEN_PREFIX_SMALL_INT    :: u8(0xC0) // 0xC0..0xDF: ZigZag -16..+15
TOKEN_PREFIX_SHARED_VAL_L :: u8(0xEC) // 0xEC..0xEF: 10-bit shared string value backref (0..1023)

TOKEN_LONG_ASCII   :: u8(0xE0)
TOKEN_LONG_UNICODE :: u8(0xE4)
TOKEN_BINARY_7BIT  :: u8(0xE8)
TOKEN_START_ARRAY  :: u8(0xF8)
TOKEN_END_ARRAY    :: u8(0xF9)
TOKEN_START_OBJECT :: u8(0xFA)
TOKEN_END_OBJECT   :: u8(0xFB)
TOKEN_STRING_END   :: u8(0xFC)
TOKEN_RAW_BINARY   :: u8(0xFD)
TOKEN_END_OF_DOC   :: u8(0xFF)

// Key mode tokens
KEY_EMPTY_STRING    :: u8(0x20)
KEY_PREFIX_LONG_REF :: u8(0x30) // 0x30..0x33: 10-bit shared key ref 0..1023
KEY_LONG_UNICODE    :: u8(0x34) // variable-length key + 0xFC
KEY_PREFIX_SHORT_REF:: u8(0x40) // 0x40..0x7F: 6-bit shared key ref 0..63
KEY_PREFIX_ASCII    :: u8(0x80) // 0x80..0xBF: short ASCII key 1..64 bytes
KEY_PREFIX_UNICODE  :: u8(0xC0) // 0xC0..0xF7: short Unicode key 2..57 bytes

zigzag_encode32 :: #force_inline proc "contextless" (v: i32) -> u32 {
	return u32((v << 1) ~ (v >> 31))
}

zigzag_decode32 :: #force_inline proc "contextless" (v: u32) -> i32 {
	return i32(v >> 1) ~ -i32(v & 1)
}

zigzag_encode64 :: #force_inline proc "contextless" (v: i64) -> u64 {
	return u64((v << 1) ~ (v >> 63))
}

zigzag_decode64 :: #force_inline proc "contextless" (v: u64) -> i64 {
	return i64(v >> 1) ~ -i64(v & 1)
}

is_pure_ascii :: proc "contextless" (s: []u8) -> bool {
	for b in s {
		if b >= 0x80 {
			return false
		}
	}
	return true
}

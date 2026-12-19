package main

// Bitcoin Script CScriptNum decoding & encoding (signed-magnitude little-endian, minimal encoding)

decode_scriptnum :: proc "contextless" (bytes: []u8, max_len: int = 4) -> (val: i64, err: ScriptError) {
	n := len(bytes)
	if n > max_len {
		return 0, .SCRIPTNUM_OVERFLOW
	}
	if n == 0 {
		return 0, .OK
	}
	// Minimal encoding check (BIP62 rule 4)
	if (bytes[n - 1] & 0x7f) == 0 {
		if n <= 1 || (bytes[n - 2] & 0x80) == 0 {
			return 0, .MINIMALDATA
		}
	}
	res: u64 = 0
	for i in 0 ..< n {
		res |= u64(bytes[i]) << u32(8 * i)
	}
	if (bytes[n - 1] & 0x80) != 0 {
		mask := ~(u64(0x80) << u32(8 * (n - 1)))
		mag := res & mask
		return -i64(mag), .OK
	}
	return i64(res), .OK
}

encode_scriptnum :: proc "contextless" (value: i64, out: []u8) -> int {
	if value == 0 {
		return 0
	}
	neg := value < 0
	absval := u64(value)
	if neg {
		absval = u64(-value)
	}
	idx := 0
	for absval > 0 {
		out[idx] = u8(absval & 0xff)
		idx += 1
		absval >>= 8
	}
	if (out[idx - 1] & 0x80) != 0 {
		out[idx] = 0x80 if neg else 0x00
		idx += 1
	} else if neg {
		out[idx - 1] |= 0x80
	}
	return idx
}

cast_to_bool :: proc "contextless" (bytes: []u8) -> bool {
	n := len(bytes)
	for i in 0 ..< n {
		if bytes[i] != 0 {
			// Negative zero (0x80 in last byte only) is false
			if i == n - 1 && bytes[i] == 0x80 {
				return false
			}
			return true
		}
	}
	return false
}

package main

import "base:intrinsics"

// Default wyhash final4 secret constants
@(rodata)
WYP_DEFAULT := [4]u64{
	0xa0761d6478bd642f,
	0xe7037ed1a0b428db,
	0x8ebc6af09c88c6e3,
	0x589965cc75374cc3,
}

// Multi-value 64x64->128-bit mum multiply returning (lo, hi)
_wymum :: #force_inline proc "contextless" (a, b: u64) -> (u64, u64) {
	r := u128(a) * u128(b)
	return u64(r), u64(r >> 64)
}

_wymix :: #force_inline proc "contextless" (a, b: u64) -> u64 {
	lo, hi := _wymum(a, b)
	return lo ~ hi
}

_wyr3 :: #force_inline proc "contextless" (p: [^]u8, k: int) -> u64 {
	return (u64(p[0]) << 16) | (u64(p[k >> 1]) << 8) | u64(p[k - 1])
}

_wyr4 :: #force_inline proc "contextless" (p: [^]u8) -> u64 {
	return u64(p[0]) | (u64(p[1]) << 8) | (u64(p[2]) << 16) | (u64(p[3]) << 24)
}

_wyr8 :: #force_inline proc "contextless" (p: [^]u8) -> u64 {
	return u64(p[0]) | (u64(p[1]) << 8) | (u64(p[2]) << 16) | (u64(p[3]) << 24) |
	       (u64(p[4]) << 32) | (u64(p[5]) << 40) | (u64(p[6]) << 48) | (u64(p[7]) << 56)
}

// Wyhash v4 (final4) 64-bit hash returning (hash, final_seed) via multi-value
wyhash_v4 :: proc "contextless" (data: []u8, seed_in: u64, secret: [4]u64) -> (u64, u64) {
	length := len(data)
	seed := seed_in ~ _wymix(seed_in ~ secret[0], secret[1])
	p := raw_data(data)

	a, b: u64
	if length <= 16 {
		if length >= 4 {
			a = (_wyr4(p) << 32) | _wyr4(p[(length >> 3) << 2:])
			b = (_wyr4(p[length - 4:]) << 32) | _wyr4(p[length - 4 - ((length >> 3) << 2):])
		} else if length > 0 {
			a = _wyr3(p, length)
			b = 0
		} else {
			a = 0
			b = 0
		}
	} else {
		i := length
		cur := p
		if i > 48 {
			see1 := seed
			see2 := seed
			for i > 48 {
				seed = _wymix(_wyr8(cur) ~ secret[1], _wyr8(cur[8:]) ~ seed)
				see1 = _wymix(_wyr8(cur[16:]) ~ secret[2], _wyr8(cur[24:]) ~ see1)
				see2 = _wymix(_wyr8(cur[32:]) ~ secret[3], _wyr8(cur[40:]) ~ see2)
				cur = cur[48:]
				i -= 48
			}
			seed ~= see1 ~ see2
		}
		for i > 16 {
			seed = _wymix(_wyr8(cur) ~ secret[1], _wyr8(cur[8:]) ~ seed)
			cur = cur[16:]
			i -= 16
		}
		// Bulk-memory tail staging for final 16 bytes
		var_tail: [16]u8
		intrinsics.mem_copy(&var_tail[0], cur[i - 16:], 16)
		a = _wyr8(&var_tail[0])
		b = _wyr8(&var_tail[8])
	}

	a ~= secret[1]
	b ~= seed
	lo, hi := _wymum(a, b)
	digest := _wymix(lo ~ secret[0] ~ u64(length), hi ~ secret[1])
	return digest, seed
}

wyrand :: #force_inline proc "contextless" (seed: ^u64) -> u64 {
	seed^ += 0xa0761d6478bd642f
	return _wymix(seed^, seed^ ~ 0xe7037ed1a0b428db)
}

wyhash_make_secret :: proc "contextless" (seed_in: u64) -> [4]u64 {
	c := [?]u8{
		15, 23, 27, 29, 30, 39, 43, 45, 46, 51, 53, 54, 57, 58, 60, 71, 75, 77,
		78, 83, 85, 86, 89, 90, 92, 99, 101, 102, 105, 106, 108, 113, 114, 116,
		120, 135, 139, 141, 142, 147, 149, 150, 153, 154, 156, 163, 165, 166,
		169, 170, 172, 177, 178, 180, 184, 195, 197, 198, 201, 202, 204, 209,
		210, 212, 216, 225, 226, 228, 232, 240,
	}
	seed := seed_in
	secret: [4]u64
	for i := 0; i < 4; i += 1 {
		ok := false
		for !ok {
			secret[i] = 0
			for j := u32(0); j < 64; j += 8 {
				secret[i] |= u64(c[wyrand(&seed) % len(c)]) << j
			}
			if (secret[i] & 1) == 0 {
				continue
			}
			ok = true
			for j := 0; j < i; j += 1 {
				if intrinsics.count_ones(secret[j] ~ secret[i]) != 32 {
					ok = false
					break
				}
			}
		}
	}
	return secret
}

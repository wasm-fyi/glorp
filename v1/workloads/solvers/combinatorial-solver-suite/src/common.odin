package main

FNV1A_OFFSET :: u64(14695981039346656037)
FNV1A_PRIME  :: u64(1099511628211)

fnv1a_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * FNV1A_PRIME
}

fnv1a_i32 :: proc "contextless" (h: u64, v: i32) -> u64 {
	return (h ~ u64(u32(v))) * FNV1A_PRIME
}

fnv1a_f64_quant :: proc "contextless" (h: u64, v: f64) -> u64 {
	// Quantize to 1e-4 precision for cross-engine bit-exactness across V8 & Wasmtime
	scaled := v * 10000.0
	q: i64
	if scaled >= 0.0 {
		q = i64(scaled + 0.5)
	} else {
		q = i64(scaled - 0.5)
	}
	return fnv1a_u64(h, transmute(u64)q)
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

abs_f64 :: proc "contextless" (x: f64) -> f64 {
	return x < 0.0 ? -x : x
}

floor_f64 :: proc "contextless" (x: f64) -> f64 {
	i := i64(x)
	fi := f64(i)
	if fi > x {
		return fi - 1.0
	}
	return fi
}

ceil_f64 :: proc "contextless" (x: f64) -> f64 {
	i := i64(x)
	fi := f64(i)
	if fi < x {
		return fi + 1.0
	}
	return fi
}

frac_f64 :: proc "contextless" (x: f64) -> f64 {
	return x - floor_f64(x)
}

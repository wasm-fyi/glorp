package main

NUM_SYMS :: 257 // 0..255 bytes + 256 EOF
EOF_SYM :: 256
FENWICK_TOP_BIT :: 256 // highest power of 2 <= NUM_SYMS
MAX_FREQ :: 16383      // 2^14 - 1, safe for 16-bit interval * freq without 32-bit overflow

FenwickModel :: struct {
	freq:     [NUM_SYMS]u32,
	tree:     [NUM_SYMS + 1]u32,
	total:    u32,
	rescales: u32,
}

fenwick_rebuild :: proc "contextless" (m: ^FenwickModel) {
	for i in 1 ..= NUM_SYMS {
		m.tree[i] = m.freq[i - 1]
	}
	for i in 1 ..= NUM_SYMS {
		p := i + (i & -i)
		if p <= NUM_SYMS {
			m.tree[p] += m.tree[i]
		}
	}
}

fenwick_init :: proc "contextless" (m: ^FenwickModel) {
	for i in 0 ..< NUM_SYMS {
		m.freq[i] = 1
	}
	m.total = NUM_SYMS
	m.rescales = 0
	fenwick_rebuild(m)
}

fenwick_prefix_sum :: #force_inline proc "contextless" (m: ^FenwickModel, count: u32) -> u32 {
	sum: u32 = 0
	idx := count
	for idx > 0 {
		sum += m.tree[idx]
		idx -= idx & (~idx + 1)
	}
	return sum
}

fenwick_get_range :: #force_inline proc "contextless" (m: ^FenwickModel, sym: u32) -> (u32, u32) {
	cum_lo := fenwick_prefix_sum(m, sym)
	cum_hi := cum_lo + m.freq[sym]
	return cum_lo, cum_hi
}

fenwick_find_symbol :: #force_inline proc "contextless" (m: ^FenwickModel, target: u32) -> (u32, u32, u32) {
	idx: u32 = 0
	cum: u32 = 0
	bit: u32 = FENWICK_TOP_BIT
	for bit > 0 {
		next := idx + bit
		if next <= NUM_SYMS && cum + m.tree[next] <= target {
			idx = next
			cum += m.tree[next]
		}
		bit >>= 1
	}
	sym := idx
	return sym, cum, cum + m.freq[sym]
}

fenwick_increment :: proc "contextless" (m: ^FenwickModel, sym: u32, step: u32) {
	if m.total + step >= MAX_FREQ {
		new_total: u32 = 0
		for i in 0 ..< NUM_SYMS {
			f := (m.freq[i] + 1) >> 1
			m.freq[i] = f
			new_total += f
		}
		m.total = new_total
		m.rescales += 1
		fenwick_rebuild(m)
	}

	m.freq[sym] += step
	m.total += step
	idx := sym + 1
	for idx <= NUM_SYMS {
		m.tree[idx] += step
		idx += idx & (~idx + 1)
	}
}

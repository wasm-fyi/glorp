package main

// Google Maglev consistent-hashing table generator (M = 65537) and O(1) 5-tuple flow router.

MAGLEV_M :: 65537
MAX_BACKENDS :: 128

Backend :: struct {
	id:      u16,
	weight:  u16,
	active:  bool,
	zone:    u8,
	name:    [24]u8,
	namelen: u8,
}

MaglevCluster :: struct {
	backends:     [MAX_BACKENDS]Backend,
	backendCount: int,
	offset:       [MAX_BACKENDS]u32,
	skip:         [MAX_BACKENDS]u32,
	nextIdx:      [MAX_BACKENDS]u32,
	lookup:       [MAGLEV_M]i16,
	slotCounts:   [MAX_BACKENDS]u32,
}

PacketFlow :: struct {
	src_ip:   u32,
	dst_ip:   u32,
	src_port: u16,
	dst_port: u16,
	proto:    u8,
}

init_backend :: proc "contextless" (b: ^Backend, id: u16, zone: u8, weight: u16, active: bool) {
	b.id = id
	b.zone = zone
	b.weight = weight
	b.active = active

	// Format "edge-zX-node-NNN"
	buf := &b.name
	buf[0] = 'e'; buf[1] = 'd'; buf[2] = 'g'; buf[3] = 'e'; buf[4] = '-'
	buf[5] = 'z'; buf[6] = '0' + zone; buf[7] = '-'
	buf[8] = 'n'; buf[9] = 'o'; buf[10] = 'd'; buf[11] = 'e'; buf[12] = '-'
	buf[13] = '0' + u8((id / 100) % 10)
	buf[14] = '0' + u8((id / 10) % 10)
	buf[15] = '0' + u8(id % 10)
	b.namelen = 16
}

build_maglev_table :: proc "contextless" (c: ^MaglevCluster) -> bool {
	for i := 0; i < MAGLEV_M; i += 1 {
		c.lookup[i] = -1
	}

	active_indices: [MAX_BACKENDS]int
	active_count := 0
	for i := 0; i < c.backendCount; i += 1 {
		c.slotCounts[i] = 0
		if c.backends[i].active {
			name_slice := c.backends[i].name[:c.backends[i].namelen]
			h1 := siphash24(0x0706050403020100, 0x0f0e0d0c0b0a0908, name_slice)
			h2 := fnv1a64_bytes(name_slice)
			c.offset[i] = u32(h1 % u64(MAGLEV_M))
			c.skip[i] = u32(h2 % u64(MAGLEV_M - 1)) + 1
			c.nextIdx[i] = 0
			active_indices[active_count] = i
			active_count += 1
		}
	}

	if active_count == 0 {
		return false
	}

	// Standard Maglev permutation filling loop
	filled := 0
	for filled < MAGLEV_M {
		for k := 0; k < active_count; k += 1 {
			bi := active_indices[k]
			off := c.offset[bi]
			skp := c.skip[bi]
			cur := c.nextIdx[bi]

			slot := (off + cur * skp) % u32(MAGLEV_M)
			for c.lookup[slot] >= 0 {
				cur += 1
				slot = (off + cur * skp) % u32(MAGLEV_M)
			}
			c.lookup[slot] = i16(c.backends[bi].id)
			c.slotCounts[bi] += 1
			c.nextIdx[bi] = cur + 1
			filled += 1
			if filled == MAGLEV_M {
				break
			}
		}
	}
	return true
}

lookup_flow :: #force_inline proc "contextless" (c: ^MaglevCluster, f: PacketFlow) -> i16 {
	// Hash canonical 5-tuple into [0, 65537)
	var_bytes: [13]u8
	var_bytes[0] = u8(f.src_ip)
	var_bytes[1] = u8(f.src_ip >> 8)
	var_bytes[2] = u8(f.src_ip >> 16)
	var_bytes[3] = u8(f.src_ip >> 24)
	var_bytes[4] = u8(f.dst_ip)
	var_bytes[5] = u8(f.dst_ip >> 8)
	var_bytes[6] = u8(f.dst_ip >> 16)
	var_bytes[7] = u8(f.dst_ip >> 24)
	var_bytes[8] = u8(f.src_port)
	var_bytes[9] = u8(f.src_port >> 8)
	var_bytes[10] = u8(f.dst_port)
	var_bytes[11] = u8(f.dst_port >> 8)
	var_bytes[12] = f.proto

	h := siphash24(0x1122334455667788, 0x99aabbccddeeff00, var_bytes[:])
	return c.lookup[h % u64(MAGLEV_M)]
}

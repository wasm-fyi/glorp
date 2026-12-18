package main

TAG_NULL :: 0
TAG_BOOL :: 1
TAG_INT  :: 2
TAG_STR  :: 3
TAG_ARR  :: 4
TAG_OBJ  :: 5

OBJ_HDR_SIZE :: 9
OBJ_ENTRY_SIZE :: 12
ARR_HDR_SIZE :: 9

put_u32 :: #force_inline proc "contextless" (buf: []u8, off: u32, v: u32) {
	buf[off + 0] = u8(v & 0xFF)
	buf[off + 1] = u8((v >> 8) & 0xFF)
	buf[off + 2] = u8((v >> 16) & 0xFF)
	buf[off + 3] = u8((v >> 24) & 0xFF)
}

get_u32 :: #force_inline proc "contextless" (buf: []u8, off: u32) -> u32 {
	return u32(buf[off + 0]) |
		(u32(buf[off + 1]) << 8) |
		(u32(buf[off + 2]) << 16) |
		(u32(buf[off + 3]) << 24)
}

put_i64 :: #force_inline proc "contextless" (buf: []u8, off: u32, v: i64) {
	u := u64(v)
	for i in u32(0) ..< 8 {
		buf[off + i] = u8((u >> (i * 8)) & 0xFF)
	}
}

get_i64 :: #force_inline proc "contextless" (buf: []u8, off: u32) -> i64 {
	u: u64 = 0
	for i in u32(0) ..< 8 {
		u |= u64(buf[off + i]) << (i * 8)
	}
	return i64(u)
}

cmp_bytes :: proc "contextless" (a: []u8, b: []u8) -> int {
	n := len(a)
	if len(b) < n {
		n = len(b)
	}
	for i in 0 ..< n {
		if a[i] < b[i] {
			return -1
		}
		if a[i] > b[i] {
			return 1
		}
	}
	if len(a) < len(b) {
		return -1
	}
	if len(a) > len(b) {
		return 1
	}
	return 0
}

node_byte_size :: proc "contextless" (buf: []u8, off: u32) -> u32 {
	tag := buf[off]
	switch tag {
	case TAG_NULL:
		return 1
	case TAG_BOOL:
		return 2
	case TAG_INT:
		return 9
	case TAG_STR:
		return 5 + get_u32(buf, off + 1)
	case TAG_ARR, TAG_OBJ:
		return get_u32(buf, off + 5)
	}
	return 1
}

write_null :: proc "contextless" (buf: []u8, pos: ^u32) -> u32 {
	off := pos^
	buf[off] = TAG_NULL
	pos^ = off + 1
	return off
}

write_bool :: proc "contextless" (buf: []u8, pos: ^u32, v: bool) -> u32 {
	off := pos^
	buf[off] = TAG_BOOL
	buf[off + 1] = v ? 1 : 0
	pos^ = off + 2
	return off
}

write_int :: proc "contextless" (buf: []u8, pos: ^u32, v: i64) -> u32 {
	off := pos^
	buf[off] = TAG_INT
	put_i64(buf, off + 1, v)
	pos^ = off + 9
	return off
}

write_str :: proc "contextless" (buf: []u8, pos: ^u32, s: []u8) -> u32 {
	off := pos^
	slen := u32(len(s))
	buf[off] = TAG_STR
	put_u32(buf, off + 1, slen)
	for i in u32(0) ..< slen {
		buf[off + 5 + i] = s[i]
	}
	pos^ = off + 5 + slen
	return off
}

ObjFieldInput :: struct {
	key:     []u8,
	val_off: u32,
	val_len: u32,
}

// Assemble a self-contained sorted JSONB object node from (key, pre-encoded child slice) pairs.
// Sorts keys lexicographically so lookups run in O(log K).
build_object_node :: proc "contextless" (
	dst: []u8,
	dst_pos: ^u32,
	src_vals: []u8,
	fields: []ObjFieldInput,
) -> u32 {
	k := u32(len(fields))
	// Sort fields by key lexicographically (insertion sort for K <= 64)
	for i in 1 ..< int(k) {
		cur := fields[i]
		j := i - 1
		for j >= 0 && cmp_bytes(fields[j].key, cur.key) > 0 {
			fields[j + 1] = fields[j]
			j -= 1
		}
		fields[j + 1] = cur
	}

	obj_off := dst_pos^
	dst[obj_off] = TAG_OBJ
	put_u32(dst, obj_off + 1, k)

	cursor := obj_off + OBJ_HDR_SIZE + k * OBJ_ENTRY_SIZE

	// Write keys blob and populate key_rel_off + key_len
	for i in u32(0) ..< k {
		kbytes := fields[i].key
		klen := u32(len(kbytes))
		e_off := obj_off + OBJ_HDR_SIZE + i * OBJ_ENTRY_SIZE
		put_u32(dst, e_off + 0, cursor - obj_off)
		put_u32(dst, e_off + 4, klen)
		for b in u32(0) ..< klen {
			dst[cursor + b] = kbytes[b]
		}
		cursor += klen
	}

	// Copy pre-encoded child value nodes contiguously and record val_rel_off
	for i in u32(0) ..< k {
		e_off := obj_off + OBJ_HDR_SIZE + i * OBJ_ENTRY_SIZE
		put_u32(dst, e_off + 8, cursor - obj_off)
		voff := fields[i].val_off
		vlen := fields[i].val_len
		for b in u32(0) ..< vlen {
			dst[cursor + b] = src_vals[voff + b]
		}
		cursor += vlen
	}

	put_u32(dst, obj_off + 5, cursor - obj_off)
	dst_pos^ = cursor
	return obj_off
}

ArrElemInput :: struct {
	val_off: u32,
	val_len: u32,
}

build_array_node :: proc "contextless" (
	dst: []u8,
	dst_pos: ^u32,
	src_vals: []u8,
	elems: []ArrElemInput,
) -> u32 {
	cnt := u32(len(elems))
	arr_off := dst_pos^
	dst[arr_off] = TAG_ARR
	put_u32(dst, arr_off + 1, cnt)

	cursor := arr_off + ARR_HDR_SIZE + cnt * 4
	for i in u32(0) ..< cnt {
		put_u32(dst, arr_off + ARR_HDR_SIZE + i * 4, cursor - arr_off)
		voff := elems[i].val_off
		vlen := elems[i].val_len
		for b in u32(0) ..< vlen {
			dst[cursor + b] = src_vals[voff + b]
		}
		cursor += vlen
	}

	put_u32(dst, arr_off + 5, cursor - arr_off)
	dst_pos^ = cursor
	return arr_off
}

// O(log K) binary search in a sorted JSONB object node
obj_lookup :: proc "contextless" (buf: []u8, obj_off: u32, key: []u8) -> (u32, bool) {
	if buf[obj_off] != TAG_OBJ {
		return 0, false
	}
	cnt := get_u32(buf, obj_off + 1)
	if cnt == 0 {
		return 0, false
	}

	lo := u32(0)
	hi := cnt
	for lo < hi {
		mid := lo + ((hi - lo) >> 1)
		e_off := obj_off + OBJ_HDR_SIZE + mid * OBJ_ENTRY_SIZE
		k_rel := get_u32(buf, e_off + 0)
		k_len := get_u32(buf, e_off + 4)
		k_slice := buf[obj_off + k_rel : obj_off + k_rel + k_len]
		c := cmp_bytes(k_slice, key)
		if c < 0 {
			lo = mid + 1
		} else if c > 0 {
			hi = mid
		} else {
			v_rel := get_u32(buf, e_off + 8)
			return obj_off + v_rel, true
		}
	}
	return 0, false
}

arr_get :: proc "contextless" (buf: []u8, arr_off: u32, idx: u32) -> (u32, bool) {
	if buf[arr_off] != TAG_ARR {
		return 0, false
	}
	cnt := get_u32(buf, arr_off + 1)
	if idx >= cnt {
		return 0, false
	}
	rel := get_u32(buf, arr_off + ARR_HDR_SIZE + idx * 4)
	return arr_off + rel, true
}

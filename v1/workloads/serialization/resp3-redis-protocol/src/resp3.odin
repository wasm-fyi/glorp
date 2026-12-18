package main

Resp_Kind :: enum u8 {
	Simple_String,
	Simple_Error,
	Integer,
	Bulk_String,
	Array,
	Null,
	Boolean,
	Double,
	Big_Number,
	Bulk_Error,
	Verbatim_String,
	Map,
	Set,
	Attribute,
	Push,
}

MAX_NODES :: 2048
MAX_CHILDREN :: 4096
MAX_STR_BYTES :: 32768
MAX_DEPTH :: 32

Resp_Node :: struct {
	kind:       Resp_Kind,
	bool_val:   bool,
	int_val:    i64,
	str_off:    u32,
	str_len:    u32,
	verb_enc:   [3]u8,
	child_off:  u32,
	child_len:  u32, // for Map/Attribute: number of KV pairs (children stored = child_len * 2)
	attr_node:  i32, // -1 if no attached attribute, otherwise node index of Attribute
}

Resp_Arena :: struct {
	nodes:      [MAX_NODES]Resp_Node,
	node_count: u32,
	children:   [MAX_CHILDREN]u32,
	child_used: u32,
	str_buf:    [MAX_STR_BYTES]u8,
	str_used:   u32,
}

arena_reset :: proc "contextless" (a: ^Resp_Arena) {
	a.node_count = 0
	a.child_used = 0
	a.str_used = 0
}

arena_alloc_node :: proc "contextless" (a: ^Resp_Arena, kind: Resp_Kind) -> (u32, bool) {
	if a.node_count >= MAX_NODES do return 0, false
	idx := a.node_count
	a.node_count += 1
	a.nodes[idx] = Resp_Node{
		kind = kind,
		attr_node = -1,
	}
	return idx, true
}

arena_copy_str :: proc "contextless" (a: ^Resp_Arena, s: []u8) -> (u32, u32, bool) {
	n := u32(len(s))
	if a.str_used + n > MAX_STR_BYTES do return 0, 0, false
	off := a.str_used
	for i in 0..<n {
		a.str_buf[off + i] = s[i]
	}
	a.str_used += n
	return off, n, true
}

arena_reserve_children :: proc "contextless" (a: ^Resp_Arena, count: u32) -> (u32, bool) {
	if a.child_used + count > MAX_CHILDREN do return 0, false
	off := a.child_used
	a.child_used += count
	return off, true
}

arena_get_str :: proc "contextless" (a: ^Resp_Arena, node_idx: u32) -> []u8 {
	n := &a.nodes[node_idx]
	return a.str_buf[n.str_off : n.str_off + n.str_len]
}

make_simple :: proc "contextless" (a: ^Resp_Arena, kind: Resp_Kind, s: []u8) -> (u32, bool) {
	idx, ok := arena_alloc_node(a, kind)
	if !ok do return 0, false
	off, n, ok2 := arena_copy_str(a, s)
	if !ok2 do return 0, false
	a.nodes[idx].str_off = off
	a.nodes[idx].str_len = n
	return idx, true
}

make_int :: proc "contextless" (a: ^Resp_Arena, v: i64) -> (u32, bool) {
	idx, ok := arena_alloc_node(a, .Integer)
	if !ok do return 0, false
	a.nodes[idx].int_val = v
	return idx, true
}

make_bool :: proc "contextless" (a: ^Resp_Arena, v: bool) -> (u32, bool) {
	idx, ok := arena_alloc_node(a, .Boolean)
	if !ok do return 0, false
	a.nodes[idx].bool_val = v
	return idx, true
}

make_null :: proc "contextless" (a: ^Resp_Arena) -> (u32, bool) {
	return arena_alloc_node(a, .Null)
}

make_verbatim :: proc "contextless" (a: ^Resp_Arena, enc: [3]u8, payload: []u8) -> (u32, bool) {
	idx, ok := arena_alloc_node(a, .Verbatim_String)
	if !ok do return 0, false
	off, n, ok2 := arena_copy_str(a, payload)
	if !ok2 do return 0, false
	a.nodes[idx].verb_enc = enc
	a.nodes[idx].str_off = off
	a.nodes[idx].str_len = n
	return idx, true
}

make_container :: proc "contextless" (a: ^Resp_Arena, kind: Resp_Kind, count: u32) -> (u32, bool) {
	idx, ok := arena_alloc_node(a, kind)
	if !ok do return 0, false
	slot_count := count
	if kind == .Map || kind == .Attribute {
		slot_count = count * 2
	}
	coff, ok2 := arena_reserve_children(a, slot_count)
	if !ok2 do return 0, false
	a.nodes[idx].child_off = coff
	a.nodes[idx].child_len = count
	return idx, true
}

Writer :: struct {
	buf: []u8,
	pos: u32,
	err: bool,
}

write_byte :: proc "contextless" (w: ^Writer, b: u8) {
	if w.err || w.pos >= u32(len(w.buf)) {
		w.err = true
		return
	}
	w.buf[w.pos] = b
	w.pos += 1
}

write_bytes :: proc "contextless" (w: ^Writer, s: []u8) {
	n := u32(len(s))
	if w.err || w.pos + n > u32(len(w.buf)) {
		w.err = true
		return
	}
	for i in 0..<n {
		w.buf[w.pos + i] = s[i]
	}
	w.pos += n
}

write_crlf :: proc "contextless" (w: ^Writer) {
	write_byte(w, '\r')
	write_byte(w, '\n')
}

write_i64 :: proc "contextless" (w: ^Writer, v: i64) {
	if v == 0 {
		write_byte(w, '0')
		return
	}
	tmp: [24]u8
	neg := v < 0
	uv: u64
	if neg {
		uv = u64(-(v + 1)) + 1
	} else {
		uv = u64(v)
	}
	n := 0
	for uv > 0 {
		tmp[n] = u8('0' + (uv % 10))
		uv /= 10
		n += 1
	}
	if neg {
		write_byte(w, '-')
	}
	for i := n - 1; i >= 0; i -= 1 {
		write_byte(w, tmp[i])
	}
}

serialize_frame :: proc "contextless" (a: ^Resp_Arena, node_idx: u32, w: ^Writer, depth: u32) {
	if w.err || depth > MAX_DEPTH || node_idx >= a.node_count {
		w.err = true
		return
	}
	n := &a.nodes[node_idx]

	if n.attr_node >= 0 && n.kind != .Attribute {
		attr := &a.nodes[u32(n.attr_node)]
		write_byte(w, '|')
		write_i64(w, i64(attr.child_len))
		write_crlf(w)
		pairs := attr.child_len * 2
		for i in 0..<pairs {
			serialize_frame(a, a.children[attr.child_off + i], w, depth + 1)
		}
	}

	s := arena_get_str(a, node_idx)
	switch n.kind {
	case .Simple_String:
		write_byte(w, '+')
		write_bytes(w, s)
		write_crlf(w)
	case .Simple_Error:
		write_byte(w, '-')
		write_bytes(w, s)
		write_crlf(w)
	case .Integer:
		write_byte(w, ':')
		write_i64(w, n.int_val)
		write_crlf(w)
	case .Bulk_String:
		write_byte(w, '$')
		write_i64(w, i64(n.str_len))
		write_crlf(w)
		write_bytes(w, s)
		write_crlf(w)
	case .Bulk_Error:
		write_byte(w, '!')
		write_i64(w, i64(n.str_len))
		write_crlf(w)
		write_bytes(w, s)
		write_crlf(w)
	case .Verbatim_String:
		write_byte(w, '=')
		write_i64(w, i64(n.str_len + 4))
		write_crlf(w)
		write_byte(w, n.verb_enc[0])
		write_byte(w, n.verb_enc[1])
		write_byte(w, n.verb_enc[2])
		write_byte(w, ':')
		write_bytes(w, s)
		write_crlf(w)
	case .Null:
		write_byte(w, '_')
		write_crlf(w)
	case .Boolean:
		write_byte(w, '#')
		write_byte(w, 't' if n.bool_val else 'f')
		write_crlf(w)
	case .Double:
		write_byte(w, ',')
		write_bytes(w, s)
		write_crlf(w)
	case .Big_Number:
		write_byte(w, '(')
		write_bytes(w, s)
		write_crlf(w)
	case .Array:
		write_byte(w, '*')
		write_i64(w, i64(n.child_len))
		write_crlf(w)
		for i in 0..<n.child_len {
			serialize_frame(a, a.children[n.child_off + i], w, depth + 1)
		}
	case .Set:
		write_byte(w, '~')
		write_i64(w, i64(n.child_len))
		write_crlf(w)
		for i in 0..<n.child_len {
			serialize_frame(a, a.children[n.child_off + i], w, depth + 1)
		}
	case .Push:
		write_byte(w, '>')
		write_i64(w, i64(n.child_len))
		write_crlf(w)
		for i in 0..<n.child_len {
			serialize_frame(a, a.children[n.child_off + i], w, depth + 1)
		}
	case .Map:
		write_byte(w, '%')
		write_i64(w, i64(n.child_len))
		write_crlf(w)
		pairs := n.child_len * 2
		for i in 0..<pairs {
			serialize_frame(a, a.children[n.child_off + i], w, depth + 1)
		}
	case .Attribute:
		write_byte(w, '|')
		write_i64(w, i64(n.child_len))
		write_crlf(w)
		pairs := n.child_len * 2
		for i in 0..<pairs {
			serialize_frame(a, a.children[n.child_off + i], w, depth + 1)
		}
	}
}

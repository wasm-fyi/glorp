package main

slice_eq :: proc "contextless" (a: ^AmfArena, s1: StrSlice, s2: StrSlice) -> bool {
	if s1.len != s2.len { return false }
	return simd_bytes_equal(a.byte_pool[s1.off:s1.off + s1.len], a.byte_pool[s2.off:s2.off + s2.len])
}

encode_string_body :: proc "contextless" (a: ^AmfArena, t: ^CodecTables, s: StrSlice, buf: []u8, pos: ^u32) -> bool {
	if s.len == 0 {
		// Empty string is always inline (U29 = 1) and never added to string reference table
		return write_u29(buf, pos, 1)
	}
	for i: u32 = 0; i < t.num_str_refs; i += 1 {
		if slice_eq(a, t.str_refs[i], s) {
			return write_u29(buf, pos, i << 1)
		}
	}
	if t.num_str_refs < MAX_REFS {
		t.str_refs[t.num_str_refs] = s
		t.num_str_refs += 1
	}
	if !write_u29(buf, pos, (s.len << 1) | 1) { return false }
	if pos^ + s.len > u32(len(buf)) { return false }
	for i: u32 = 0; i < s.len; i += 1 {
		buf[pos^ + i] = a.byte_pool[s.off + i]
	}
	pos^ += s.len
	return true
}

decode_string_body :: proc "contextless" (a: ^AmfArena, t: ^CodecTables, buf: []u8, pos: ^u32) -> (StrSlice, bool) {
	hdr, ok := read_u29(buf, pos)
	if !ok { return StrSlice{}, false }
	if (hdr & 1) == 0 {
		ref_idx := hdr >> 1
		if ref_idx >= t.num_str_refs { return StrSlice{}, false }
		return t.str_refs[ref_idx], true
	}
	slen := hdr >> 1
	if slen == 0 {
		return StrSlice{0, 0}, true
	}
	if pos^ + slen > u32(len(buf)) { return StrSlice{}, false }
	s := arena_push_bytes(a, buf[pos^:pos^ + slen])
	pos^ += slen
	if t.num_str_refs < MAX_REFS {
		t.str_refs[t.num_str_refs] = s
		t.num_str_refs += 1
	}
	return s, true
}

find_obj_ref :: proc "contextless" (t: ^CodecTables, vid: ValId) -> (u32, bool) {
	for i: u32 = 0; i < t.num_obj_refs; i += 1 {
		if t.obj_vals[i] == vid {
			return i, true
		}
	}
	return 0, false
}

register_obj_ref :: proc "contextless" (t: ^CodecTables, vid: ValId) {
	if t.num_obj_refs < MAX_REFS {
		t.obj_vals[t.num_obj_refs] = vid
		t.num_obj_refs += 1
	}
}

find_trait_ref :: proc "contextless" (t: ^CodecTables, tid: TraitId) -> (u32, bool) {
	for i: u32 = 0; i < t.num_trait_refs; i += 1 {
		if t.trait_ids[i] == tid {
			return i, true
		}
	}
	return 0, false
}

encode_value :: proc "contextless" (a: ^AmfArena, t: ^CodecTables, vid: ValId, buf: []u8, pos: ^u32) -> bool {
	if vid < 0 || u32(vid) >= a.num_values { return false }
	v := &a.values[vid]

	switch v.kind {
	case AMF3_UNDEFINED, AMF3_NULL, AMF3_FALSE, AMF3_TRUE:
		return write_u8(buf, pos, v.kind)

	case AMF3_INTEGER:
		if !write_u8(buf, pos, AMF3_INTEGER) { return false }
		return write_u29(buf, pos, u32(v.int_val))

	case AMF3_DOUBLE:
		if !write_u8(buf, pos, AMF3_DOUBLE) { return false }
		return write_be_f64(buf, pos, v.dbl_val)

	case AMF3_STRING:
		if !write_u8(buf, pos, AMF3_STRING) { return false }
		return encode_string_body(a, t, v.str_val, buf, pos)

	case AMF3_DATE:
		if !write_u8(buf, pos, AMF3_DATE) { return false }
		if idx, found := find_obj_ref(t, vid); found {
			return write_u29(buf, pos, idx << 1)
		}
		register_obj_ref(t, vid)
		if !write_u29(buf, pos, 1) { return false }
		return write_be_f64(buf, pos, v.dbl_val)

	case AMF3_BYTEARRAY:
		if !write_u8(buf, pos, AMF3_BYTEARRAY) { return false }
		if idx, found := find_obj_ref(t, vid); found {
			return write_u29(buf, pos, idx << 1)
		}
		register_obj_ref(t, vid)
		if !write_u29(buf, pos, (v.elem_count << 1) | 1) { return false }
		if pos^ + v.elem_count > u32(len(buf)) { return false }
		for i: u32 = 0; i < v.elem_count; i += 1 {
			buf[pos^ + i] = a.byte_pool[v.elem_start + i]
		}
		pos^ += v.elem_count
		return true

	case AMF3_ARRAY:
		if !write_u8(buf, pos, AMF3_ARRAY) { return false }
		if idx, found := find_obj_ref(t, vid); found {
			return write_u29(buf, pos, idx << 1)
		}
		register_obj_ref(t, vid)
		if !write_u29(buf, pos, (v.elem_count << 1) | 1) { return false }
		// Associative key-value pairs followed by empty string terminator
		for i: u32 = 0; i < v.prop_count; i += 1 {
			p := a.props[v.prop_start + i]
			if !encode_string_body(a, t, p.key, buf, pos) { return false }
			if !encode_value(a, t, p.val, buf, pos) { return false }
		}
		if !encode_string_body(a, t, StrSlice{0, 0}, buf, pos) { return false }
		for i: u32 = 0; i < v.elem_count; i += 1 {
			if !encode_value(a, t, a.val_elems[v.elem_start + i], buf, pos) { return false }
		}
		return true

	case AMF3_OBJECT:
		if !write_u8(buf, pos, AMF3_OBJECT) { return false }
		if idx, found := find_obj_ref(t, vid); found {
			return write_u29(buf, pos, idx << 1)
		}
		// Register object BEFORE encoding child properties so cycles resolve!
		register_obj_ref(t, vid)

		tr := &a.traits[v.trait_id]
		if tidx, found := find_trait_ref(t, v.trait_id); found {
			if !write_u29(buf, pos, (tidx << 2) | 0x01) { return false }
		} else {
			if t.num_trait_refs < MAX_TRAITS {
				t.trait_ids[t.num_trait_refs] = v.trait_id
				t.num_trait_refs += 1
			}
			dyn_bit := u32(1) if tr.is_dynamic else u32(0)
			hdr := (tr.sealed_count << 4) | (dyn_bit << 3) | 0x03
			if !write_u29(buf, pos, hdr) { return false }
			if !encode_string_body(a, t, tr.class_name, buf, pos) { return false }
			for i: u32 = 0; i < tr.sealed_count; i += 1 {
				if !encode_string_body(a, t, tr.sealed_names[i], buf, pos) { return false }
			}
		}

		// Sealed property values in trait order
		for i: u32 = 0; i < tr.sealed_count; i += 1 {
			if !encode_value(a, t, a.props[v.prop_start + i].val, buf, pos) { return false }
		}
		// Dynamic properties if trait.is_dynamic
		if tr.is_dynamic {
			for i := tr.sealed_count; i < v.prop_count; i += 1 {
				p := a.props[v.prop_start + i]
				if !encode_string_body(a, t, p.key, buf, pos) { return false }
				if !encode_value(a, t, p.val, buf, pos) { return false }
			}
			if !encode_string_body(a, t, StrSlice{0, 0}, buf, pos) { return false }
		}
		return true

	case AMF3_VEC_INT, AMF3_VEC_UINT:
		if !write_u8(buf, pos, v.kind) { return false }
		if idx, found := find_obj_ref(t, vid); found {
			return write_u29(buf, pos, idx << 1)
		}
		register_obj_ref(t, vid)
		if !write_u29(buf, pos, (v.elem_count << 1) | 1) { return false }
		if !write_u8(buf, pos, 1 if v.fixed_vec else 0) { return false }
		for i: u32 = 0; i < v.elem_count; i += 1 {
			if !write_be_u32(buf, pos, u32(a.i32_elems[v.elem_start + i])) { return false }
		}
		return true

	case AMF3_VEC_DOUBLE:
		if !write_u8(buf, pos, AMF3_VEC_DOUBLE) { return false }
		if idx, found := find_obj_ref(t, vid); found {
			return write_u29(buf, pos, idx << 1)
		}
		register_obj_ref(t, vid)
		if !write_u29(buf, pos, (v.elem_count << 1) | 1) { return false }
		if !write_u8(buf, pos, 1 if v.fixed_vec else 0) { return false }
		for i: u32 = 0; i < v.elem_count; i += 1 {
			if !write_be_f64(buf, pos, a.f64_elems[v.elem_start + i]) { return false }
		}
		return true

	case AMF3_VEC_OBJECT:
		if !write_u8(buf, pos, AMF3_VEC_OBJECT) { return false }
		if idx, found := find_obj_ref(t, vid); found {
			return write_u29(buf, pos, idx << 1)
		}
		register_obj_ref(t, vid)
		if !write_u29(buf, pos, (v.elem_count << 1) | 1) { return false }
		if !write_u8(buf, pos, 1 if v.fixed_vec else 0) { return false }
		if !encode_string_body(a, t, v.str_val, buf, pos) { return false }
		for i: u32 = 0; i < v.elem_count; i += 1 {
			if !encode_value(a, t, a.val_elems[v.elem_start + i], buf, pos) { return false }
		}
		return true
	}
	return false
}

decode_value :: proc "contextless" (a: ^AmfArena, t: ^CodecTables, buf: []u8, pos: ^u32) -> (ValId, bool) {
	marker, ok := read_u8(buf, pos)
	if !ok { return -1, false }

	switch marker {
	case AMF3_UNDEFINED, AMF3_NULL, AMF3_FALSE, AMF3_TRUE:
		vid := arena_new_val(a, marker)
		if vid < 0 { return -1, false }
		a.values[vid].bool_val = (marker == AMF3_TRUE)
		return vid, true

	case AMF3_INTEGER:
		u, uok := read_u29(buf, pos)
		if !uok { return -1, false }
		vid := arena_new_val(a, AMF3_INTEGER)
		if vid < 0 { return -1, false }
		a.values[vid].int_val = u29_to_i29(u)
		return vid, true

	case AMF3_DOUBLE:
		d, dok := read_be_f64(buf, pos)
		if !dok { return -1, false }
		vid := arena_new_val(a, AMF3_DOUBLE)
		if vid < 0 { return -1, false }
		a.values[vid].dbl_val = d
		return vid, true

	case AMF3_STRING:
		s, sok := decode_string_body(a, t, buf, pos)
		if !sok { return -1, false }
		vid := arena_new_val(a, AMF3_STRING)
		if vid < 0 { return -1, false }
		a.values[vid].str_val = s
		return vid, true

	case AMF3_DATE:
		hdr, hok := read_u29(buf, pos)
		if !hok { return -1, false }
		if (hdr & 1) == 0 {
			idx := hdr >> 1
			if idx >= t.num_obj_refs { return -1, false }
			return t.obj_vals[idx], true
		}
		vid := arena_new_val(a, AMF3_DATE)
		if vid < 0 { return -1, false }
		register_obj_ref(t, vid)
		d, dok := read_be_f64(buf, pos)
		if !dok { return -1, false }
		a.values[vid].dbl_val = d
		return vid, true

	case AMF3_BYTEARRAY:
		hdr, hok := read_u29(buf, pos)
		if !hok { return -1, false }
		if (hdr & 1) == 0 {
			idx := hdr >> 1
			if idx >= t.num_obj_refs { return -1, false }
			return t.obj_vals[idx], true
		}
		blen := hdr >> 1
		if pos^ + blen > u32(len(buf)) { return -1, false }
		vid := arena_new_val(a, AMF3_BYTEARRAY)
		if vid < 0 { return -1, false }
		register_obj_ref(t, vid)
		sl := arena_push_bytes(a, buf[pos^:pos^ + blen])
		pos^ += blen
		a.values[vid].elem_start = sl.off
		a.values[vid].elem_count = sl.len
		return vid, true

	case AMF3_ARRAY:
		hdr, hok := read_u29(buf, pos)
		if !hok { return -1, false }
		if (hdr & 1) == 0 {
			idx := hdr >> 1
			if idx >= t.num_obj_refs { return -1, false }
			return t.obj_vals[idx], true
		}
		dense_len := hdr >> 1
		vid := arena_new_val(a, AMF3_ARRAY)
		if vid < 0 { return -1, false }
		register_obj_ref(t, vid)

		// Associative part until empty string
		p_start := a.num_props
		p_cnt: u32 = 0
		for {
			k, kok := decode_string_body(a, t, buf, pos)
			if !kok { return -1, false }
			if k.len == 0 { break }
			pv, pok := decode_value(a, t, buf, pos)
			if !pok || a.num_props >= MAX_PROPS { return -1, false }
			a.props[a.num_props] = PropEntry{key = k, val = pv}
			a.num_props += 1
			p_cnt += 1
		}
		e_start := a.num_val_elems
		if e_start + dense_len > MAX_ELEMS { return -1, false }
		a.num_val_elems += dense_len
		for i: u32 = 0; i < dense_len; i += 1 {
			ev, eok := decode_value(a, t, buf, pos)
			if !eok { return -1, false }
			a.val_elems[e_start + i] = ev
		}
		a.values[vid].prop_start = p_start
		a.values[vid].prop_count = p_cnt
		a.values[vid].elem_start = e_start
		a.values[vid].elem_count = dense_len
		return vid, true

	case AMF3_OBJECT:
		hdr, hok := read_u29(buf, pos)
		if !hok { return -1, false }
		if (hdr & 1) == 0 {
			idx := hdr >> 1
			if idx >= t.num_obj_refs { return -1, false }
			return t.obj_vals[idx], true
		}
		vid := arena_new_val(a, AMF3_OBJECT)
		if vid < 0 { return -1, false }
		// Pre-register in obj_refs BEFORE decoding properties for cyclic object support
		register_obj_ref(t, vid)

		tid: TraitId = -1
		if (hdr & 0x03) == 0x01 {
			tref := hdr >> 2
			if tref >= t.num_trait_refs { return -1, false }
			tid = t.trait_ids[tref]
		} else if (hdr & 0x07) == 0x03 {
			if a.num_traits >= MAX_TRAITS { return -1, false }
			tid = TraitId(a.num_traits)
			a.num_traits += 1
			tr := &a.traits[tid]
			tr.is_dynamic = ((hdr >> 3) & 1) != 0
			tr.sealed_count = hdr >> 4
			if tr.sealed_count > 16 { return -1, false }
			cn, cok := decode_string_body(a, t, buf, pos)
			if !cok { return -1, false }
			tr.class_name = cn
			for i: u32 = 0; i < tr.sealed_count; i += 1 {
				sn, sok := decode_string_body(a, t, buf, pos)
				if !sok { return -1, false }
				tr.sealed_names[i] = sn
			}
			if t.num_trait_refs < MAX_TRAITS {
				t.trait_ids[t.num_trait_refs] = tid
				t.num_trait_refs += 1
			}
		} else {
			return -1, false
		}

		tr := &a.traits[tid]
		// Reserve sealed property slots contiguously; decode recursive values into temp or reserve first
		p_start := a.num_props
		if p_start + tr.sealed_count > MAX_PROPS { return -1, false }
		a.num_props += tr.sealed_count
		for i: u32 = 0; i < tr.sealed_count; i += 1 {
			pv, pok := decode_value(a, t, buf, pos)
			if !pok { return -1, false }
			a.props[p_start + i] = PropEntry{key = tr.sealed_names[i], val = pv}
		}
		p_cnt := tr.sealed_count
		if tr.is_dynamic {
			// For dynamic objects, collect keys/vals (note: nested objects don't shift p_start if we store in temp array)
			tmp_props: [16]PropEntry
			tmp_n: u32 = 0
			for {
				dk, dok := decode_string_body(a, t, buf, pos)
				if !dok { return -1, false }
				if dk.len == 0 { break }
				dv, vok := decode_value(a, t, buf, pos)
				if !vok || tmp_n >= 16 { return -1, false }
				tmp_props[tmp_n] = PropEntry{key = dk, val = dv}
				tmp_n += 1
			}
			// Append dynamic props right after sealed if no nested props intervened, else copy all
			if a.num_props == p_start + tr.sealed_count && a.num_props + tmp_n <= MAX_PROPS {
				for i: u32 = 0; i < tmp_n; i += 1 {
					a.props[a.num_props + i] = tmp_props[i]
				}
				a.num_props += tmp_n
			} else if tmp_n > 0 {
				if a.num_props + tr.sealed_count + tmp_n > MAX_PROPS { return -1, false }
				new_start := a.num_props
				for i: u32 = 0; i < tr.sealed_count; i += 1 {
					a.props[new_start + i] = a.props[p_start + i]
				}
				for i: u32 = 0; i < tmp_n; i += 1 {
					a.props[new_start + tr.sealed_count + i] = tmp_props[i]
				}
				p_start = new_start
				a.num_props += tr.sealed_count + tmp_n
			}
			p_cnt += tmp_n
		}
		a.values[vid].trait_id = tid
		a.values[vid].prop_start = p_start
		a.values[vid].prop_count = p_cnt
		return vid, true

	case AMF3_VEC_INT, AMF3_VEC_UINT:
		hdr, hok := read_u29(buf, pos)
		if !hok { return -1, false }
		if (hdr & 1) == 0 {
			idx := hdr >> 1
			if idx >= t.num_obj_refs { return -1, false }
			return t.obj_vals[idx], true
		}
		cnt := hdr >> 1
		fx, fok := read_u8(buf, pos)
		if !fok { return -1, false }
		vid := arena_new_val(a, marker)
		if vid < 0 { return -1, false }
		register_obj_ref(t, vid)
		e_start := a.num_i32_elems
		if e_start + cnt > MAX_ELEMS { return -1, false }
		a.num_i32_elems += cnt
		for i: u32 = 0; i < cnt; i += 1 {
			w, wok := read_be_u32(buf, pos)
			if !wok { return -1, false }
			a.i32_elems[e_start + i] = i32(w)
		}
		a.values[vid].fixed_vec = (fx != 0)
		a.values[vid].elem_start = e_start
		a.values[vid].elem_count = cnt
		return vid, true

	case AMF3_VEC_DOUBLE:
		hdr, hok := read_u29(buf, pos)
		if !hok { return -1, false }
		if (hdr & 1) == 0 {
			idx := hdr >> 1
			if idx >= t.num_obj_refs { return -1, false }
			return t.obj_vals[idx], true
		}
		cnt := hdr >> 1
		fx, fok := read_u8(buf, pos)
		if !fok { return -1, false }
		vid := arena_new_val(a, AMF3_VEC_DOUBLE)
		if vid < 0 { return -1, false }
		register_obj_ref(t, vid)
		e_start := a.num_f64_elems
		if e_start + cnt > MAX_ELEMS { return -1, false }
		a.num_f64_elems += cnt
		for i: u32 = 0; i < cnt; i += 1 {
			d, dok := read_be_f64(buf, pos)
			if !dok { return -1, false }
			a.f64_elems[e_start + i] = d
		}
		a.values[vid].fixed_vec = (fx != 0)
		a.values[vid].elem_start = e_start
		a.values[vid].elem_count = cnt
		return vid, true

	case AMF3_VEC_OBJECT:
		hdr, hok := read_u29(buf, pos)
		if !hok { return -1, false }
		if (hdr & 1) == 0 {
			idx := hdr >> 1
			if idx >= t.num_obj_refs { return -1, false }
			return t.obj_vals[idx], true
		}
		cnt := hdr >> 1
		fx, fok := read_u8(buf, pos)
		if !fok { return -1, false }
		vid := arena_new_val(a, AMF3_VEC_OBJECT)
		if vid < 0 { return -1, false }
		register_obj_ref(t, vid)
		tname, tok := decode_string_body(a, t, buf, pos)
		if !tok { return -1, false }
		e_start := a.num_val_elems
		if e_start + cnt > MAX_ELEMS { return -1, false }
		a.num_val_elems += cnt
		for i: u32 = 0; i < cnt; i += 1 {
			ev, eok := decode_value(a, t, buf, pos)
			if !eok { return -1, false }
			a.val_elems[e_start + i] = ev
		}
		a.values[vid].fixed_vec = (fx != 0)
		a.values[vid].str_val = tname
		a.values[vid].elem_start = e_start
		a.values[vid].elem_count = cnt
		return vid, true
	}
	return -1, false
}

// Cycle-safe AST digest using indirect dispatch table (exercises reference-types)
DigestFn :: #type proc "contextless" (a: ^AmfArena, vid: ValId, visited: ^[MAX_VALUES]u8, depth: u32) -> u64

mix64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in ~ v
	h *= 0x100000001b3
	h ~= h >> 33
	h *= 0xff51afd7ed558ccd
	h ~= h >> 33
	return h
}

digest_scalar :: proc "contextless" (a: ^AmfArena, vid: ValId, visited: ^[MAX_VALUES]u8, depth: u32) -> u64 {
	v := &a.values[vid]
	h := mix64(0xcbf29ce484222325, u64(v.kind))
	switch v.kind {
	case AMF3_INTEGER:
		h = mix64(h, u64(u32(v.int_val)))
	case AMF3_DOUBLE, AMF3_DATE:
		h = mix64(h, transmute(u64)v.dbl_val)
	case AMF3_STRING:
		for i: u32 = 0; i < v.str_val.len; i += 1 {
			h = mix64(h, u64(a.byte_pool[v.str_val.off + i]))
		}
	case AMF3_BYTEARRAY:
		h = mix64(h, u64(v.elem_count))
		for i: u32 = 0; i < v.elem_count; i += 1 {
			h = mix64(h, u64(a.byte_pool[v.elem_start + i]))
		}
	}
	return h
}

digest_vector :: proc "contextless" (a: ^AmfArena, vid: ValId, visited: ^[MAX_VALUES]u8, depth: u32) -> u64 {
	v := &a.values[vid]
	h := mix64(0xcbf29ce484222325, u64(v.kind))
	h = mix64(h, u64(v.elem_count))
	if v.kind == AMF3_VEC_INT || v.kind == AMF3_VEC_UINT {
		h = mix64(h, simd_i32_digest(a.i32_elems[v.elem_start:v.elem_start + v.elem_count]))
	} else if v.kind == AMF3_VEC_DOUBLE {
		for i: u32 = 0; i < v.elem_count; i += 1 {
			h = mix64(h, transmute(u64)a.f64_elems[v.elem_start + i])
		}
	} else if v.kind == AMF3_VEC_OBJECT {
		for i: u32 = 0; i < v.elem_count; i += 1 {
			h = mix64(h, digest_value(a, a.val_elems[v.elem_start + i], visited, depth + 1))
		}
	}
	return h
}

digest_object :: proc "contextless" (a: ^AmfArena, vid: ValId, visited: ^[MAX_VALUES]u8, depth: u32) -> u64 {
	v := &a.values[vid]
	h := mix64(0xcbf29ce484222325, u64(v.kind))
	h = mix64(h, u64(v.prop_count))
	h = mix64(h, u64(v.elem_count))
	for i: u32 = 0; i < v.prop_count; i += 1 {
		p := a.props[v.prop_start + i]
		h = mix64(h, u64(p.key.len))
		h = mix64(h, digest_value(a, p.val, visited, depth + 1))
	}
	for i: u32 = 0; i < v.elem_count; i += 1 {
		h = mix64(h, digest_value(a, a.val_elems[v.elem_start + i], visited, depth + 1))
	}
	return h
}

digest_value :: proc "contextless" (a: ^AmfArena, vid: ValId, visited: ^[MAX_VALUES]u8, depth: u32) -> u64 {
	if vid < 0 || depth > 32 { return 0xBAD }
	if visited[vid] != 0 {
		return mix64(0xCAFEBABECAFEBABE, u64(vid))
	}
	visited[vid] = 1
	fns := [3]DigestFn{digest_scalar, digest_vector, digest_object}
	k := a.values[vid].kind
	slot := 0
	if k >= AMF3_VEC_INT && k <= AMF3_VEC_OBJECT {
		slot = 1
	} else if k == AMF3_ARRAY || k == AMF3_OBJECT {
		slot = 2
	}
	return fns[slot](a, vid, visited, depth)
}

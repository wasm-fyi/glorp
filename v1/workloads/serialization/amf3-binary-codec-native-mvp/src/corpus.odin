package main

make_int :: proc "contextless" (a: ^AmfArena, v: i32) -> ValId {
	id := arena_new_val(a, AMF3_INTEGER)
	a.values[id].int_val = v
	return id
}

make_dbl :: proc "contextless" (a: ^AmfArena, d: f64) -> ValId {
	id := arena_new_val(a, AMF3_DOUBLE)
	a.values[id].dbl_val = d
	return id
}

make_str :: proc "contextless" (a: ^AmfArena, s: string) -> ValId {
	id := arena_new_val(a, AMF3_STRING)
	a.values[id].str_val = arena_push_str(a, s)
	return id
}

make_bool :: proc "contextless" (a: ^AmfArena, b: bool) -> ValId {
	return arena_new_val(a, AMF3_TRUE if b else AMF3_FALSE)
}

make_bytearray :: proc "contextless" (a: ^AmfArena, seed: u32, count: u32) -> ValId {
	id := arena_new_val(a, AMF3_BYTEARRAY)
	off := a.byte_len
	x := seed
	for i: u32 = 0; i < count; i += 1 {
		x ~= x << 13
		x ~= x >> 17
		x ~= x << 5
		a.byte_pool[off + i] = u8(x & 0xFF)
	}
	a.byte_len += count
	a.values[id].elem_start = off
	a.values[id].elem_count = count
	return id
}

build_cyclic_rpc_graph :: proc "contextless" (a: ^AmfArena) -> ValId {
	// Trait 0: "org.glorp.RpcNode" with 3 sealed fields: id, name, next
	tid := TraitId(a.num_traits)
	a.num_traits += 1
	a.traits[tid].class_name = arena_push_str(a, "org.glorp.RpcNode")
	a.traits[tid].is_dynamic = true
	a.traits[tid].sealed_count = 3
	a.traits[tid].sealed_names[0] = arena_push_str(a, "id")
	a.traits[tid].sealed_names[1] = arena_push_str(a, "name")
	a.traits[tid].sealed_names[2] = arena_push_str(a, "next")

	// Allocate nodeA and nodeB
	nodeA := arena_new_val(a, AMF3_OBJECT)
	nodeB := arena_new_val(a, AMF3_OBJECT)
	nullV := arena_new_val(a, AMF3_NULL)

	// Shared string & ByteArray & Vector.<int> & Vector.<double>
	shared_tag := make_str(a, "cluster-us-west-2")
	ba := make_bytearray(a, 0xA1B2C3D4, 256)

	vint := arena_new_val(a, AMF3_VEC_INT)
	vi_start := a.num_i32_elems
	for i: u32 = 0; i < 64; i += 1 {
		a.i32_elems[vi_start + i] = i32(i * 17 - 500)
	}
	a.num_i32_elems += 64
	a.values[vint].fixed_vec = true
	a.values[vint].elem_start = vi_start
	a.values[vint].elem_count = 64

	vdbl := arena_new_val(a, AMF3_VEC_DOUBLE)
	vd_start := a.num_f64_elems
	for i: u32 = 0; i < 16; i += 1 {
		a.f64_elems[vd_start + i] = f64(i) * 1.25 - 4.5
	}
	a.num_f64_elems += 16
	a.values[vdbl].fixed_vec = false
	a.values[vdbl].elem_start = vd_start
	a.values[vdbl].elem_count = 16

	// Vector.<Object> referencing nodeB and nodeA
	vobj := arena_new_val(a, AMF3_VEC_OBJECT)
	vo_start := a.num_val_elems
	a.val_elems[vo_start + 0] = nodeA
	a.val_elems[vo_start + 1] = nodeB
	a.val_elems[vo_start + 2] = ba
	a.num_val_elems += 3
	a.values[vobj].fixed_vec = true
	a.values[vobj].str_val = arena_push_str(a, "org.glorp.RpcNode")
	a.values[vobj].elem_start = vo_start
	a.values[vobj].elem_count = 3

	// nodeB props (3 sealed + 2 dynamic, pointing back to nodeA -> cycle!)
	pb_start := a.num_props
	a.props[pb_start + 0] = PropEntry{key = a.traits[tid].sealed_names[0], val = make_int(a, -42)}
	a.props[pb_start + 1] = PropEntry{key = a.traits[tid].sealed_names[1], val = shared_tag}
	a.props[pb_start + 2] = PropEntry{key = a.traits[tid].sealed_names[2], val = nodeA} // cycle!
	a.props[pb_start + 3] = PropEntry{key = arena_push_str(a, "payload"), val = ba}
	a.props[pb_start + 4] = PropEntry{key = arena_push_str(a, "metrics"), val = vdbl}
	a.num_props += 5
	a.values[nodeB].trait_id = tid
	a.values[nodeB].prop_start = pb_start
	a.values[nodeB].prop_count = 5

	// nodeA props (3 sealed + 3 dynamic)
	pa_start := a.num_props
	a.props[pa_start + 0] = PropEntry{key = a.traits[tid].sealed_names[0], val = make_int(a, 268435455)}
	a.props[pa_start + 1] = PropEntry{key = a.traits[tid].sealed_names[1], val = shared_tag}
	a.props[pa_start + 2] = PropEntry{key = a.traits[tid].sealed_names[2], val = nodeB}
	a.props[pa_start + 3] = PropEntry{key = arena_push_str(a, "vec_i32"), val = vint}
	a.props[pa_start + 4] = PropEntry{key = arena_push_str(a, "vec_obj"), val = vobj}
	a.props[pa_start + 5] = PropEntry{key = arena_push_str(a, "payload"), val = ba} // obj ref reuse!
	a.num_props += 6
	a.values[nodeA].trait_id = tid
	a.values[nodeA].prop_start = pa_start
	a.values[nodeA].prop_count = 6

	// Root Date + Array envelope
	dt := arena_new_val(a, AMF3_DATE)
	a.values[dt].dbl_val = 1734567890000.0

	arr := arena_new_val(a, AMF3_ARRAY)
	ap_start := a.num_props
	a.props[ap_start + 0] = PropEntry{key = arena_push_str(a, "region"), val = shared_tag}
	a.props[ap_start + 1] = PropEntry{key = arena_push_str(a, "ts"), val = dt}
	a.num_props += 2

	ae_start := a.num_val_elems
	a.val_elems[ae_start + 0] = nodeA
	a.val_elems[ae_start + 1] = nodeB
	a.val_elems[ae_start + 2] = make_bool(a, true)
	a.val_elems[ae_start + 3] = make_bool(a, false)
	a.val_elems[ae_start + 4] = nullV
	a.val_elems[ae_start + 5] = make_dbl(a, 3.14159265358979)
	a.num_val_elems += 6

	a.values[arr].prop_start = ap_start
	a.values[arr].prop_count = 2
	a.values[arr].elem_start = ae_start
	a.values[arr].elem_count = 6

	return arr
}

package main

AMF3_UNDEFINED  :: u8(0x00)
AMF3_NULL       :: u8(0x01)
AMF3_FALSE      :: u8(0x02)
AMF3_TRUE       :: u8(0x03)
AMF3_INTEGER    :: u8(0x04)
AMF3_DOUBLE     :: u8(0x05)
AMF3_STRING     :: u8(0x06)
AMF3_XML_DOC    :: u8(0x07)
AMF3_DATE       :: u8(0x08)
AMF3_ARRAY      :: u8(0x09)
AMF3_OBJECT     :: u8(0x0A)
AMF3_XML        :: u8(0x0B)
AMF3_BYTEARRAY  :: u8(0x0C)
AMF3_VEC_INT    :: u8(0x0D)
AMF3_VEC_UINT   :: u8(0x0E)
AMF3_VEC_DOUBLE :: u8(0x0F)
AMF3_VEC_OBJECT :: u8(0x10)

MAX_VALUES   :: 512
MAX_TRAITS   :: 64
MAX_PROPS    :: 1024
MAX_REFS     :: 256
MAX_BYTES    :: 16384
MAX_ELEMS    :: 2048
MAX_WIRE     :: 16384

ValId :: i32
TraitId :: i32

StrSlice :: struct {
	off: u32,
	len: u32,
}

AmfTrait :: struct {
	class_name:     StrSlice,
	is_dynamic:     bool,
	sealed_count:   u32,
	sealed_names:   [16]StrSlice,
}

PropEntry :: struct {
	key: StrSlice,
	val: ValId,
}

AmfValue :: struct {
	kind:       u8,
	bool_val:   bool,
	fixed_vec:  bool,
	int_val:    i32,
	dbl_val:    f64,
	str_val:    StrSlice,
	trait_id:   TraitId,
	prop_start: u32,
	prop_count: u32, // for Object: sealed+dynamic props; for Array: assoc props
	elem_start: u32, // into val_elems / i32_elems / f64_elems / byte_pool
	elem_count: u32,
}

AmfArena :: struct {
	values:       [MAX_VALUES]AmfValue,
	num_values:   u32,
	traits:       [MAX_TRAITS]AmfTrait,
	num_traits:   u32,
	props:        [MAX_PROPS]PropEntry,
	num_props:    u32,
	val_elems:    [MAX_ELEMS]ValId,
	num_val_elems: u32,
	i32_elems:    [MAX_ELEMS]i32,
	num_i32_elems: u32,
	f64_elems:    [MAX_ELEMS]f64,
	num_f64_elems: u32,
	byte_pool:    [MAX_BYTES]u8,
	byte_len:     u32,
}

CodecTables :: struct {
	// Encode string ref table (slices in arena.byte_pool)
	str_refs:      [MAX_REFS]StrSlice,
	num_str_refs:  u32,
	// Encode trait ref table (TraitId -> ref idx)
	trait_ids:     [MAX_TRAITS]TraitId,
	num_trait_refs: u32,
	// Encode/decode object ref table (ValId -> ref idx or ref idx -> ValId)
	obj_vals:      [MAX_REFS]ValId,
	num_obj_refs:  u32,
}

arena_reset :: proc "contextless" (a: ^AmfArena) {
	a.num_values = 0
	a.num_traits = 0
	a.num_props = 0
	a.num_val_elems = 0
	a.num_i32_elems = 0
	a.num_f64_elems = 0
	a.byte_len = 0
}

tables_reset :: proc "contextless" (t: ^CodecTables) {
	t.num_str_refs = 0
	t.num_trait_refs = 0
	t.num_obj_refs = 0
}

arena_push_bytes :: proc "contextless" (a: ^AmfArena, data: []u8) -> StrSlice {
	n := u32(len(data))
	if a.byte_len + n > MAX_BYTES {
		return StrSlice{0, 0}
	}
	off := a.byte_len
	for i: u32 = 0; i < n; i += 1 {
		a.byte_pool[off + i] = data[i]
	}
	a.byte_len += n
	return StrSlice{off, n}
}

arena_push_str :: proc "contextless" (a: ^AmfArena, s: string) -> StrSlice {
	return arena_push_bytes(a, transmute([]u8)s)
}

arena_new_val :: proc "contextless" (a: ^AmfArena, kind: u8) -> ValId {
	if a.num_values >= MAX_VALUES {
		return -1
	}
	id := ValId(a.num_values)
	a.num_values += 1
	a.values[id] = AmfValue{kind = kind, trait_id = -1}
	return id
}

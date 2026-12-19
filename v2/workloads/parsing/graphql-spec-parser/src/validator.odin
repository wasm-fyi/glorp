package main

// Validation Error Flag Bits (for exact spec rule verification)
Val_Err :: enum u32 {
	UNKNOWN_DIRECTIVE      = 0,
	INVALID_DIR_LOCATION   = 1,
	DUPLICATE_NON_REP_DIR  = 2,
	MISSING_REQ_ARG        = 3,
	UNKNOWN_FIELD          = 4,
	FRAGMENT_CYCLE         = 5,
	UNKNOWN_FRAGMENT       = 6,
	UNUSED_FRAGMENT        = 7,
	UNDEFINED_VARIABLE     = 8,
	UNUSED_VARIABLE        = 9,
	NON_INPUT_VAR_TYPE     = 10,
	DUPLICATE_OP_OR_FRAG   = 11,
	INTERFACE_MISMATCH     = 12,
	LEAF_SELECTION_ERROR   = 13,
}

Val_Err_Set :: bit_set[Val_Err; u32]

Schema_Type_Kind :: enum u8 {
	Builtin_Scalar = 1,
	Scalar,
	Object,
	Interface,
	Union,
	Enum,
	Input_Object,
}

Schema_Type_Entry :: struct {
	name:      Span,
	builtin:   string, // non-empty for built-in scalars
	kind:      Schema_Type_Kind,
	def_idx:   i32,    // primary def idx in schema_doc
	ext_idx:   i32,    // optional extension def idx (-1 if none)
}

Schema_Dir_Entry :: struct {
	name:       Span,
	builtin:    string,
	locs:       Dir_Loc_Set,
	repeatable: bool,
	def_idx:    i32, // -1 if builtin
	req_arg:    string, // builtin required arg name ("if" for @skip/@include, "url" for @specifiedBy)
}

MAX_SCHEMA_TYPES :: 128
MAX_SCHEMA_DIRS  :: 64
MAX_FRAG_TABLE   :: 64
MAX_OP_VARS      :: 64

Schema_Index :: struct {
	slex:       ^Lexer_State,
	sdoc:       ^Doc_Arena,
	types:      [MAX_SCHEMA_TYPES]Schema_Type_Entry,
	type_count: i32,
	dirs:       [MAX_SCHEMA_DIRS]Schema_Dir_Entry,
	dir_count:  i32,
	query_root: i32,
	mut_root:   i32,
	sub_root:   i32,
}

Val_Result :: struct {
	err_flags:          Val_Err_Set,
	err_count:          u32,
	dirs_checked:       u32,
	fields_checked:     u32,
	vars_checked:       u32,
	frags_checked:      u32,
	ifaces_checked:     u32,
}

g_schema_idx: Schema_Index

schema_type_matches :: proc "contextless" (idx: ^Schema_Index, te: Schema_Type_Entry, lex: ^Lexer_State, nm: Span) -> bool {
	if len(te.builtin) > 0 {
		return span_eq_str(lex, nm, te.builtin)
	}
	return span_eq_cross(idx.slex, te.name, lex, nm)
}

schema_find_type :: proc "contextless" (idx: ^Schema_Index, lex: ^Lexer_State, nm: Span) -> i32 {
	for i: i32 = 0; i < idx.type_count; i += 1 {
		if schema_type_matches(idx, idx.types[i], lex, nm) do return i
	}
	return -1
}

schema_find_type_str :: proc "contextless" (idx: ^Schema_Index, lit: string) -> i32 {
	for i: i32 = 0; i < idx.type_count; i += 1 {
		te := idx.types[i]
		if len(te.builtin) > 0 {
			if te.builtin == lit do return i
		} else if span_eq_str(idx.slex, te.name, lit) {
			return i
		}
	}
	return -1
}

schema_find_dir :: proc "contextless" (idx: ^Schema_Index, lex: ^Lexer_State, nm: Span) -> i32 {
	for i: i32 = 0; i < idx.dir_count; i += 1 {
		de := idx.dirs[i]
		if len(de.builtin) > 0 {
			if span_eq_str(lex, nm, de.builtin) do return i
		} else if span_eq_cross(idx.slex, de.name, lex, nm) {
			return i
		}
	}
	return -1
}

unwrap_type_ref :: proc "contextless" (doc: ^Doc_Arena, ref_idx: i32) -> Span {
	cur := ref_idx
	for cur >= 0 && cur < doc.type_count {
		tr := doc.type_refs[cur]
		if tr.kind == .Named do return tr.name
		cur = tr.inner
	}
	return Span{}
}

is_non_null_type :: proc "contextless" (doc: ^Doc_Arena, ref_idx: i32) -> bool {
	if ref_idx < 0 || ref_idx >= doc.type_count do return false
	return doc.type_refs[ref_idx].kind == .Non_Null
}

build_schema_index :: proc "contextless" (idx: ^Schema_Index, slex: ^Lexer_State, sdoc: ^Doc_Arena, res: ^Val_Result) {
	idx.slex = slex
	idx.sdoc = sdoc
	idx.type_count = 0
	idx.dir_count = 0
	idx.query_root = -1
	idx.mut_root = -1
	idx.sub_root = -1

	// Register GraphQL built-in scalar types
	builtins := [5]string{"Int", "Float", "String", "Boolean", "ID"}
	for b in builtins {
		idx.types[idx.type_count] = Schema_Type_Entry{builtin = b, kind = .Builtin_Scalar, def_idx = -1, ext_idx = -1}
		idx.type_count += 1
	}

	// Register GraphQL built-in directives (@skip, @include, @deprecated, @specifiedBy, @oneOf)
	idx.dirs[idx.dir_count] = Schema_Dir_Entry{
		builtin = "skip",
		locs    = {.FIELD, .FRAGMENT_SPREAD, .INLINE_FRAGMENT},
		def_idx = -1,
		req_arg = "if",
	}
	idx.dir_count += 1
	idx.dirs[idx.dir_count] = Schema_Dir_Entry{
		builtin = "include",
		locs    = {.FIELD, .FRAGMENT_SPREAD, .INLINE_FRAGMENT},
		def_idx = -1,
		req_arg = "if",
	}
	idx.dir_count += 1
	idx.dirs[idx.dir_count] = Schema_Dir_Entry{
		builtin = "deprecated",
		locs    = {.FIELD_DEFINITION, .ARGUMENT_DEFINITION, .INPUT_FIELD_DEFINITION, .ENUM_VALUE},
		def_idx = -1,
	}
	idx.dir_count += 1
	idx.dirs[idx.dir_count] = Schema_Dir_Entry{
		builtin = "specifiedBy",
		locs    = {.SCALAR},
		def_idx = -1,
		req_arg = "url",
	}
	idx.dir_count += 1
	idx.dirs[idx.dir_count] = Schema_Dir_Entry{
		builtin = "oneOf",
		locs    = {.INPUT_OBJECT},
		def_idx = -1,
	}
	idx.dir_count += 1

	// Index SDL definitions
	query_sp, mut_sp, sub_sp: Span
	for i: i32 = 0; i < sdoc.def_count; i += 1 {
		d := sdoc.defs[i]
		#partial switch d.kind {
		case .Schema_Def, .Extend_Schema:
			if d.query_type.len > 0 do query_sp = d.query_type
			if d.mut_type.len > 0 do mut_sp = d.mut_type
			if d.sub_type.len > 0 do sub_sp = d.sub_type
		case .Scalar_Def:
			if idx.type_count < MAX_SCHEMA_TYPES {
				idx.types[idx.type_count] = Schema_Type_Entry{name = d.name, kind = .Scalar, def_idx = i, ext_idx = -1}
				idx.type_count += 1
			}
		case .Object_Def:
			if idx.type_count < MAX_SCHEMA_TYPES {
				idx.types[idx.type_count] = Schema_Type_Entry{name = d.name, kind = .Object, def_idx = i, ext_idx = -1}
				idx.type_count += 1
			}
		case .Interface_Def:
			if idx.type_count < MAX_SCHEMA_TYPES {
				idx.types[idx.type_count] = Schema_Type_Entry{name = d.name, kind = .Interface, def_idx = i, ext_idx = -1}
				idx.type_count += 1
			}
		case .Union_Def:
			if idx.type_count < MAX_SCHEMA_TYPES {
				idx.types[idx.type_count] = Schema_Type_Entry{name = d.name, kind = .Union, def_idx = i, ext_idx = -1}
				idx.type_count += 1
			}
		case .Enum_Def:
			if idx.type_count < MAX_SCHEMA_TYPES {
				idx.types[idx.type_count] = Schema_Type_Entry{name = d.name, kind = .Enum, def_idx = i, ext_idx = -1}
				idx.type_count += 1
			}
		case .Input_Object_Def:
			if idx.type_count < MAX_SCHEMA_TYPES {
				idx.types[idx.type_count] = Schema_Type_Entry{name = d.name, kind = .Input_Object, def_idx = i, ext_idx = -1}
				idx.type_count += 1
			}
		case .Directive_Def:
			if idx.dir_count < MAX_SCHEMA_DIRS {
				idx.dirs[idx.dir_count] = Schema_Dir_Entry{
					name       = d.name,
					locs       = d.dir_locs,
					repeatable = d.repeatable,
					def_idx    = i,
				}
				idx.dir_count += 1
			}
		}
	}

	// Attach `extend type` / `extend interface` extensions
	for i: i32 = 0; i < sdoc.def_count; i += 1 {
		d := sdoc.defs[i]
		if d.kind == .Extend_Object || d.kind == .Extend_Interface || d.kind == .Extend_Input {
			ti := schema_find_type(idx, slex, d.name)
			if ti >= 0 {
				idx.types[ti].ext_idx = i
			}
		}
	}

	// Resolve root operation types (default Query / Mutation / Subscription)
	if query_sp.len > 0 {
		idx.query_root = schema_find_type(idx, slex, query_sp)
	} else {
		idx.query_root = schema_find_type_str(idx, "Query")
	}
	if mut_sp.len > 0 {
		idx.mut_root = schema_find_type(idx, slex, mut_sp)
	} else {
		idx.mut_root = schema_find_type_str(idx, "Mutation")
	}
	if sub_sp.len > 0 {
		idx.sub_root = schema_find_type(idx, slex, sub_sp)
	} else {
		idx.sub_root = schema_find_type_str(idx, "Subscription")
	}

	// Validate SDL directives and interface implementations
	validate_sdl_schema(idx, res)
}

record_err :: proc "contextless" (res: ^Val_Result, e: Val_Err) {
	res.err_flags += {e}
	res.err_count += 1
}

validate_directives_list :: proc "contextless" (
	idx: ^Schema_Index,
	lex: ^Lexer_State,
	doc: ^Doc_Arena,
	ds: i32,
	dc: i32,
	res: ^Val_Result,
) {
	for i: i32 = 0; i < dc; i += 1 {
		did := doc.children[ds + i]
		dn := doc.directives[did]
		res.dirs_checked += 1

		sdi := schema_find_dir(idx, lex, dn.name)
		if sdi < 0 {
			record_err(res, .UNKNOWN_DIRECTIVE)
			continue
		}
		sd := idx.dirs[sdi]
		if !(dn.loc in sd.locs) {
			record_err(res, .INVALID_DIR_LOCATION)
		}
		// Check non-repeatable uniqueness
		if !sd.repeatable {
			for j: i32 = 0; j < i; j += 1 {
				prev := doc.directives[doc.children[ds + j]]
				if span_eq(lex, prev.name, dn.name) {
					record_err(res, .DUPLICATE_NON_REP_DIR)
					break
				}
			}
		}
		// Check required non-null arguments (without default value)
		if len(sd.req_arg) > 0 {
			found := false
			for a: i32 = 0; a < dn.args_count; a += 1 {
				arg := doc.args[doc.children[dn.args_start + a]]
				if span_eq_str(lex, arg.name, sd.req_arg) {
					found = true
					break
				}
			}
			if !found {
				record_err(res, .MISSING_REQ_ARG)
			}
		} else if sd.def_idx >= 0 {
			dd := idx.sdoc.defs[sd.def_idx]
			for m: i32 = 0; m < dd.members_count; m += 1 {
				iv := idx.sdoc.input_vals[idx.sdoc.children[dd.members_start + m]]
				if is_non_null_type(idx.sdoc, iv.type_ref) && iv.default_val < 0 {
					found := false
					for a: i32 = 0; a < dn.args_count; a += 1 {
						arg := doc.args[doc.children[dn.args_start + a]]
						if span_eq_cross(idx.slex, iv.name, lex, arg.name) {
							found = true
							break
						}
					}
					if !found {
						record_err(res, .MISSING_REQ_ARG)
					}
				}
			}
		}
	}
}

schema_find_field :: proc "contextless" (idx: ^Schema_Index, type_idx: i32, lex: ^Lexer_State, fname: Span) -> i32 {
	if type_idx < 0 || type_idx >= idx.type_count do return -1
	te := idx.types[type_idx]
	if te.def_idx >= 0 {
		d := idx.sdoc.defs[te.def_idx]
		for m: i32 = 0; m < d.members_count; m += 1 {
			fid := idx.sdoc.children[d.members_start + m]
			f := idx.sdoc.field_defs[fid]
			if span_eq_cross(idx.slex, f.name, lex, fname) do return fid
		}
	}
	if te.ext_idx >= 0 {
		d := idx.sdoc.defs[te.ext_idx]
		for m: i32 = 0; m < d.members_count; m += 1 {
			fid := idx.sdoc.children[d.members_start + m]
			f := idx.sdoc.field_defs[fid]
			if span_eq_cross(idx.slex, f.name, lex, fname) do return fid
		}
	}
	return -1
}

validate_sdl_schema :: proc "contextless" (idx: ^Schema_Index, res: ^Val_Result) {
	sdoc := idx.sdoc
	slex := idx.slex
	for i: i32 = 0; i < sdoc.def_count; i += 1 {
		d := sdoc.defs[i]
		if d.dirs_count > 0 {
			validate_directives_list(idx, slex, sdoc, d.dirs_start, d.dirs_count, res)
		}
		if d.kind == .Object_Def || d.kind == .Interface_Def || d.kind == .Extend_Object || d.kind == .Extend_Interface {
			for m: i32 = 0; m < d.members_count; m += 1 {
				f := sdoc.field_defs[sdoc.children[d.members_start + m]]
				if f.dirs_count > 0 {
					validate_directives_list(idx, slex, sdoc, f.dirs_start, f.dirs_count, res)
				}
				for a: i32 = 0; a < f.args_count; a += 1 {
					iv := sdoc.input_vals[sdoc.children[f.args_start + a]]
					if iv.dirs_count > 0 {
						validate_directives_list(idx, slex, sdoc, iv.dirs_start, iv.dirs_count, res)
					}
				}
			}
		}
		// Check interface implementation completeness for Object and Interface types
		if (d.kind == .Object_Def || d.kind == .Interface_Def) && d.impl_count > 0 {
			ti := schema_find_type(idx, slex, d.name)
			for k: i32 = 0; k < d.impl_count; k += 1 {
				isp := sdoc.spans[sdoc.children[d.impl_start + k]]
				iface_idx := schema_find_type(idx, slex, isp)
				res.ifaces_checked += 1
				if iface_idx < 0 || idx.types[iface_idx].kind != .Interface {
					record_err(res, .INTERFACE_MISMATCH)
					continue
				}
				idef := sdoc.defs[idx.types[iface_idx].def_idx]
				for m: i32 = 0; m < idef.members_count; m += 1 {
					ifld := sdoc.field_defs[sdoc.children[idef.members_start + m]]
					if schema_find_field(idx, ti, slex, ifld.name) < 0 {
						record_err(res, .INTERFACE_MISMATCH)
					}
				}
			}
		}
	}
}

// Executable Document Validation State
Frag_Entry :: struct {
	name:      Span,
	def_idx:   i32,
	color:     u8, // 0=unvisited, 1=visiting, 2=visited
	used:      bool,
}

Op_Var_Entry :: struct {
	name:     Span,
	type_ref: i32,
	used:     bool,
}

Exec_Validator :: struct {
	idx:        ^Schema_Index,
	lex:        ^Lexer_State,
	doc:        ^Doc_Arena,
	res:        ^Val_Result,
	frags:      [MAX_FRAG_TABLE]Frag_Entry,
	frag_count: i32,
	vars:       [MAX_OP_VARS]Op_Var_Entry,
	var_count:  i32,
	frag_visit_gen: [MAX_FRAG_TABLE]u32,
	cur_gen:    u32,
}

g_exec_val: Exec_Validator

ev_find_frag :: proc "contextless" (ev: ^Exec_Validator, nm: Span) -> i32 {
	for i: i32 = 0; i < ev.frag_count; i += 1 {
		if span_eq(ev.lex, ev.frags[i].name, nm) do return i
	}
	return -1
}

ev_find_var :: proc "contextless" (ev: ^Exec_Validator, nm: Span) -> i32 {
	for i: i32 = 0; i < ev.var_count; i += 1 {
		if span_eq(ev.lex, ev.vars[i].name, nm) do return i
	}
	return -1
}

ev_check_value_vars :: proc "contextless" (ev: ^Exec_Validator, val_idx: i32) {
	if val_idx < 0 || val_idx >= ev.doc.val_count do return
	v := ev.doc.values[val_idx]
	#partial switch v.kind {
	case .Variable:
		ev.res.vars_checked += 1
		vi := ev_find_var(ev, v.span)
		if vi < 0 {
			record_err(ev.res, .UNDEFINED_VARIABLE)
		} else {
			ev.vars[vi].used = true
		}
	case .List:
		for i: i32 = 0; i < v.list_count; i += 1 {
			ev_check_value_vars(ev, ev.doc.children[v.list_start + i])
		}
	case .Object:
		for i: i32 = 0; i < v.list_count; i += 1 {
			of := ev.doc.obj_fields[ev.doc.children[v.list_start + i]]
			ev_check_value_vars(ev, of.value_idx)
		}
	}
}

ev_check_args_vars :: proc "contextless" (ev: ^Exec_Validator, as: i32, ac: i32) {
	for i: i32 = 0; i < ac; i += 1 {
		arg := ev.doc.args[ev.doc.children[as + i]]
		ev_check_value_vars(ev, arg.value_idx)
	}
}

ev_check_dirs_and_vars :: proc "contextless" (ev: ^Exec_Validator, ds: i32, dc: i32) {
	if dc == 0 do return
	validate_directives_list(ev.idx, ev.lex, ev.doc, ds, dc, ev.res)
	for i: i32 = 0; i < dc; i += 1 {
		dn := ev.doc.directives[ev.doc.children[ds + i]]
		ev_check_args_vars(ev, dn.args_start, dn.args_count)
	}
}

ev_detect_frag_cycles_sels :: proc "contextless" (ev: ^Exec_Validator, ss: i32, sc: i32) {
	for i: i32 = 0; i < sc; i += 1 {
		sel := ev.doc.selections[ev.doc.children[ss + i]]
		switch sel.kind {
		case .Field:
			if sel.sels_count > 0 {
				ev_detect_frag_cycles_sels(ev, sel.sels_start, sel.sels_count)
			}
		case .Inline_Fragment:
			ev_detect_frag_cycles_sels(ev, sel.sels_start, sel.sels_count)
		case .Fragment_Spread:
			fi := ev_find_frag(ev, sel.name)
			if fi >= 0 {
				if ev.frags[fi].color == 1 {
					record_err(ev.res, .FRAGMENT_CYCLE)
				} else if ev.frags[fi].color == 0 {
					ev_dfs_frag(ev, fi)
				}
			}
		}
	}
}

ev_dfs_frag :: proc "contextless" (ev: ^Exec_Validator, fi: i32) {
	ev.frags[fi].color = 1
	fd := ev.doc.defs[ev.frags[fi].def_idx]
	ev_detect_frag_cycles_sels(ev, fd.sels_start, fd.sels_count)
	ev.frags[fi].color = 2
}

ev_validate_selection_set :: proc "contextless" (ev: ^Exec_Validator, parent_type: i32, ss: i32, sc: i32) {
	for i: i32 = 0; i < sc; i += 1 {
		sel := ev.doc.selections[ev.doc.children[ss + i]]
		ev_check_dirs_and_vars(ev, sel.dirs_start, sel.dirs_count)

		switch sel.kind {
		case .Field:
			ev.res.fields_checked += 1
			ev_check_args_vars(ev, sel.args_start, sel.args_count)
			// Meta introspection fields `__typename`, `__schema`, `__type`
			if span_eq_str(ev.lex, sel.name, "__typename") {
				if sel.sels_count > 0 do record_err(ev.res, .LEAF_SELECTION_ERROR)
				continue
			}
			if span_eq_str(ev.lex, sel.name, "__schema") || span_eq_str(ev.lex, sel.name, "__type") {
				continue
			}
			if parent_type < 0 do continue
			pt := ev.idx.types[parent_type]
			if pt.kind == .Union {
				// On unions, only __typename is allowed directly outside inline/named fragments
				record_err(ev.res, .UNKNOWN_FIELD)
				continue
			}
			fid := schema_find_field(ev.idx, parent_type, ev.lex, sel.name)
			if fid < 0 {
				record_err(ev.res, .UNKNOWN_FIELD)
				continue
			}
			fdef := ev.idx.sdoc.field_defs[fid]
			// Check required non-null arguments on this field
			for a: i32 = 0; a < fdef.args_count; a += 1 {
				iv := ev.idx.sdoc.input_vals[ev.idx.sdoc.children[fdef.args_start + a]]
				if is_non_null_type(ev.idx.sdoc, iv.type_ref) && iv.default_val < 0 {
					found := false
					for k: i32 = 0; k < sel.args_count; k += 1 {
						arg := ev.doc.args[ev.doc.children[sel.args_start + k]]
						if span_eq_cross(ev.idx.slex, iv.name, ev.lex, arg.name) {
							found = true
							break
						}
					}
					if !found {
						record_err(ev.res, .MISSING_REQ_ARG)
					}
				}
			}
			// Resolve field return type
			ret_name := unwrap_type_ref(ev.idx.sdoc, fdef.type_ref)
			ret_ti := schema_find_type(ev.idx, ev.idx.slex, ret_name)
			if ret_ti >= 0 {
				rk := ev.idx.types[ret_ti].kind
				is_leaf := rk == .Builtin_Scalar || rk == .Scalar || rk == .Enum
				if is_leaf && sel.sels_count > 0 {
					record_err(ev.res, .LEAF_SELECTION_ERROR)
				} else if !is_leaf && sel.sels_count == 0 {
					record_err(ev.res, .LEAF_SELECTION_ERROR)
				} else if sel.sels_count > 0 {
					ev_validate_selection_set(ev, ret_ti, sel.sels_start, sel.sels_count)
				}
			}
		case .Inline_Fragment:
			target_ti := parent_type
			if sel.name.len > 0 {
				target_ti = schema_find_type(ev.idx, ev.lex, sel.name)
				if target_ti < 0 {
					record_err(ev.res, .UNKNOWN_FIELD)
				}
			}
			ev_validate_selection_set(ev, target_ti, sel.sels_start, sel.sels_count)
		case .Fragment_Spread:
			ev.res.frags_checked += 1
			fi := ev_find_frag(ev, sel.name)
			if fi < 0 {
				record_err(ev.res, .UNKNOWN_FRAGMENT)
				continue
			}
			ev.frags[fi].used = true
			// Avoid infinite recursion if cycle exists
			if ev.frag_visit_gen[fi] == ev.cur_gen do continue
			ev.frag_visit_gen[fi] = ev.cur_gen
			fd := ev.doc.defs[ev.frags[fi].def_idx]
			ft := schema_find_type(ev.idx, ev.lex, fd.type_cond)
			ev_check_dirs_and_vars(ev, fd.dirs_start, fd.dirs_count)
			ev_validate_selection_set(ev, ft, fd.sels_start, fd.sels_count)
		}
	}
}

validate_executable_doc :: proc "contextless" (idx: ^Schema_Index, lex: ^Lexer_State, doc: ^Doc_Arena, res: ^Val_Result) {
	ev := &g_exec_val
	ev.idx = idx
	ev.lex = lex
	ev.doc = doc
	ev.res = res
	defer ev.res = nil
	ev.frag_count = 0
	ev.var_count = 0
	ev.cur_gen = 0

	// 1. Collect fragments & check unique operation / fragment names
	op_count := 0
	anon_op_count := 0
	for i: i32 = 0; i < doc.def_count; i += 1 {
		d := doc.defs[i]
		#partial switch d.kind {
		case .Fragment_Def:
			if ev_find_frag(ev, d.name) >= 0 {
				record_err(res, .DUPLICATE_OP_OR_FRAG)
			} else if ev.frag_count < MAX_FRAG_TABLE {
				ev.frags[ev.frag_count] = Frag_Entry{name = d.name, def_idx = i}
				ev.frag_visit_gen[ev.frag_count] = 0
				ev.frag_count += 1
			}
		case .Op_Query, .Op_Mutation, .Op_Subscription:
			op_count += 1
			if d.name.len == 0 {
				anon_op_count += 1
			} else {
				for j: i32 = 0; j < i; j += 1 {
					prev := doc.defs[j]
					if (prev.kind == .Op_Query || prev.kind == .Op_Mutation || prev.kind == .Op_Subscription) && prev.name.len > 0 {
						if span_eq(lex, prev.name, d.name) {
							record_err(res, .DUPLICATE_OP_OR_FRAG)
							break
						}
					}
				}
			}
		}
	}
	if anon_op_count > 0 && op_count > 1 {
		record_err(res, .DUPLICATE_OP_OR_FRAG)
	}

	// 2. Detect fragment cycles across all defined fragments
	for fi: i32 = 0; fi < ev.frag_count; fi += 1 {
		if ev.frags[fi].color == 0 {
			ev_dfs_frag(ev, fi)
		}
	}

	// 3. Validate each OperationDefinition with its Variable Type-Ref Table
	for i: i32 = 0; i < doc.def_count; i += 1 {
		d := doc.defs[i]
		if d.kind != .Op_Query && d.kind != .Op_Mutation && d.kind != .Op_Subscription do continue

		ev.var_count = 0
		for v: i32 = 0; v < d.vars_count; v += 1 {
			vd := doc.var_defs[doc.children[d.vars_start + v]]
			res.vars_checked += 1
			if ev_find_var(ev, vd.name) >= 0 {
				record_err(res, .DUPLICATE_OP_OR_FRAG)
			} else if ev.var_count < MAX_OP_VARS {
				ev.vars[ev.var_count] = Op_Var_Entry{name = vd.name, type_ref = vd.type_ref, used = false}
				ev.var_count += 1
			}
			// Check variable type is an Input Type (Scalar / Enum / Input_Object)
			base_sp := unwrap_type_ref(doc, vd.type_ref)
			ti := schema_find_type(idx, lex, base_sp)
			if ti < 0 {
				record_err(res, .NON_INPUT_VAR_TYPE)
			} else {
				tk := idx.types[ti].kind
				if tk != .Builtin_Scalar && tk != .Scalar && tk != .Enum && tk != .Input_Object {
					record_err(res, .NON_INPUT_VAR_TYPE)
				}
			}
			if vd.dirs_count > 0 {
				validate_directives_list(idx, lex, doc, vd.dirs_start, vd.dirs_count, res)
			}
		}

		ev_check_dirs_and_vars(ev, d.dirs_start, d.dirs_count)

		root_ti := idx.query_root
		if d.kind == .Op_Mutation do root_ti = idx.mut_root
		if d.kind == .Op_Subscription do root_ti = idx.sub_root

		ev.cur_gen += 1
		ev_validate_selection_set(ev, root_ti, d.sels_start, d.sels_count)

		// Check all declared variables were used
		for v: i32 = 0; v < ev.var_count; v += 1 {
			if !ev.vars[v].used {
				record_err(res, .UNUSED_VARIABLE)
			}
		}
	}

	// 4. Check no unused fragments
	for fi: i32 = 0; fi < ev.frag_count; fi += 1 {
		if !ev.frags[fi].used {
			record_err(res, .UNUSED_FRAGMENT)
		}
	}
}

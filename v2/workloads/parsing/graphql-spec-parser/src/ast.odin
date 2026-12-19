package main

MAX_TYPE_REFS   :: 2048
MAX_VALUES      :: 2048
MAX_OBJ_FIELDS  :: 1024
MAX_ARGS        :: 2048
MAX_DIRECTIVES  :: 1024
MAX_SELECTIONS  :: 2048
MAX_VAR_DEFS    :: 512
MAX_DEFS        :: 256
MAX_FIELD_DEFS  :: 1024
MAX_INPUT_VALS  :: 1024
MAX_ENUM_VALS   :: 512
MAX_SPANS       :: 1024
MAX_CHILDREN    :: 8192
MAX_SCRATCH     :: 2048

// Directive Location Bitflags (GraphQL October 2021 Spec)
Dir_Loc :: enum u32 {
	QUERY                  = 0,
	MUTATION               = 1,
	SUBSCRIPTION           = 2,
	FIELD                  = 3,
	FRAGMENT_DEFINITION    = 4,
	FRAGMENT_SPREAD        = 5,
	INLINE_FRAGMENT        = 6,
	VARIABLE_DEFINITION    = 7,
	SCHEMA                 = 8,
	SCALAR                 = 9,
	OBJECT                 = 10,
	FIELD_DEFINITION       = 11,
	ARGUMENT_DEFINITION    = 12,
	INTERFACE              = 13,
	UNION                  = 14,
	ENUM                   = 15,
	ENUM_VALUE             = 16,
	INPUT_OBJECT           = 17,
	INPUT_FIELD_DEFINITION = 18,
}

Dir_Loc_Set :: bit_set[Dir_Loc; u32]

Type_Ref_Kind :: enum u8 {
	Named = 1,
	List,
	Non_Null,
}

Type_Ref :: struct {
	kind:  Type_Ref_Kind,
	name:  Span,
	inner: i32, // for List and Non_Null
}

Value_Kind :: enum u8 {
	Invalid = 0,
	Variable,
	Int,
	Float,
	String,
	Boolean,
	Null,
	Enum,
	List,
	Object,
}

Value_Node :: struct {
	kind:       Value_Kind,
	span:       Span,
	int_val:    i64,
	flt_val:    f64,
	bool_val:   bool,
	list_start: i32, // indices into Children (Value_Node or Object_Field)
	list_count: i32,
}

Obj_Field_Node :: struct {
	name:      Span,
	value_idx: i32,
}

Arg_Node :: struct {
	name:      Span,
	value_idx: i32,
}

Directive_Node :: struct {
	name:       Span,
	args_start: i32,
	args_count: i32,
	loc:        Dir_Loc,
}

Selection_Kind :: enum u8 {
	Field = 1,
	Fragment_Spread,
	Inline_Fragment,
}

Selection_Node :: struct {
	kind:        Selection_Kind,
	alias:       Span, // for Field (len == 0 if none)
	name:        Span, // Field name, FragmentSpread name, or InlineFragment type condition
	args_start:  i32,
	args_count:  i32,
	dirs_start:  i32,
	dirs_count:  i32,
	sels_start:  i32, // sub-selection set
	sels_count:  i32,
}

Var_Def_Node :: struct {
	name:        Span,
	type_ref:    i32,
	default_val: i32, // -1 if none
	dirs_start:  i32,
	dirs_count:  i32,
}

Field_Def_Node :: struct {
	desc:       Span,
	name:       Span,
	args_start: i32, // indices into input_vals via children
	args_count: i32,
	type_ref:   i32,
	dirs_start: i32,
	dirs_count: i32,
}

Input_Val_Def :: struct {
	desc:        Span,
	name:        Span,
	type_ref:    i32,
	default_val: i32,
	dirs_start:  i32,
	dirs_count:  i32,
}

Enum_Val_Def :: struct {
	desc:       Span,
	name:       Span,
	dirs_start: i32,
	dirs_count: i32,
}

Def_Kind :: enum u8 {
	Invalid = 0,
	Op_Query,
	Op_Mutation,
	Op_Subscription,
	Fragment_Def,
	Schema_Def,
	Scalar_Def,
	Object_Def,
	Interface_Def,
	Union_Def,
	Enum_Def,
	Input_Object_Def,
	Directive_Def,
	Extend_Schema,
	Extend_Object,
	Extend_Interface,
	Extend_Union,
	Extend_Enum,
	Extend_Input,
}

Def_Node :: struct {
	kind:         Def_Kind,
	desc:         Span,
	name:         Span,
	type_cond:    Span, // Fragment_Def `on TypeName`
	vars_start:   i32,  // Op variable definitions
	vars_count:   i32,
	dirs_start:   i32,
	dirs_count:   i32,
	sels_start:   i32,  // Op / Fragment selection set
	sels_count:   i32,
	impl_start:   i32,  // Object / Interface `implements A & B`, Union members (indices into spans)
	impl_count:   i32,
	members_start: i32, // Field_Defs / Input_Val_Defs / Enum_Val_Defs / Directive args
	members_count: i32,
	dir_locs:     Dir_Loc_Set,
	repeatable:   bool,
	// Schema root operation type names
	query_type:   Span,
	mut_type:     Span,
	sub_type:     Span,
}

Doc_Arena :: struct {
	type_refs:    [MAX_TYPE_REFS]Type_Ref,
	type_count:   i32,
	values:       [MAX_VALUES]Value_Node,
	val_count:    i32,
	obj_fields:   [MAX_OBJ_FIELDS]Obj_Field_Node,
	obj_f_count:  i32,
	args:         [MAX_ARGS]Arg_Node,
	arg_count:    i32,
	directives:   [MAX_DIRECTIVES]Directive_Node,
	dir_count:    i32,
	selections:   [MAX_SELECTIONS]Selection_Node,
	sel_count:    i32,
	var_defs:     [MAX_VAR_DEFS]Var_Def_Node,
	var_count:    i32,
	defs:         [MAX_DEFS]Def_Node,
	def_count:    i32,
	field_defs:   [MAX_FIELD_DEFS]Field_Def_Node,
	fdef_count:   i32,
	input_vals:   [MAX_INPUT_VALS]Input_Val_Def,
	ival_count:   i32,
	enum_vals:    [MAX_ENUM_VALS]Enum_Val_Def,
	eval_count:   i32,
	spans:        [MAX_SPANS]Span,
	span_count:   i32,
	children:     [MAX_CHILDREN]i32,
	child_count:  i32,
	scratch:      [MAX_SCRATCH]i32,
	scratch_top:  i32,
	parse_errors: u32,
}

g_schema_lex: Lexer_State
g_schema_doc: Doc_Arena
g_exec_doc:   Doc_Arena

arena_reset :: proc "contextless" (a: ^Doc_Arena) {
	a.type_count = 0
	a.val_count = 0
	a.obj_f_count = 0
	a.arg_count = 0
	a.dir_count = 0
	a.sel_count = 0
	a.var_count = 0
	a.def_count = 0
	a.fdef_count = 0
	a.ival_count = 0
	a.eval_count = 0
	a.span_count = 0
	a.child_count = 0
	a.scratch_top = 0
	a.parse_errors = 0
}

push_scratch :: proc "contextless" (a: ^Doc_Arena, v: i32) {
	if a.scratch_top < MAX_SCRATCH {
		a.scratch[a.scratch_top] = v
		a.scratch_top += 1
	}
}

commit_scratch :: proc "contextless" (a: ^Doc_Arena, mark: i32) -> (i32, i32) {
	start := a.child_count
	for i := mark; i < a.scratch_top; i += 1 {
		if a.child_count < MAX_CHILDREN {
			a.children[a.child_count] = a.scratch[i]
			a.child_count += 1
		}
	}
	a.scratch_top = mark
	return start, a.child_count - start
}

add_type_ref :: proc "contextless" (a: ^Doc_Arena, n: Type_Ref) -> i32 {
	if a.type_count >= MAX_TYPE_REFS do return -1
	id := a.type_count
	a.type_refs[id] = n
	a.type_count += 1
	return id
}

add_value :: proc "contextless" (a: ^Doc_Arena, n: Value_Node) -> i32 {
	if a.val_count >= MAX_VALUES do return -1
	id := a.val_count
	a.values[id] = n
	a.val_count += 1
	return id
}

add_obj_field :: proc "contextless" (a: ^Doc_Arena, n: Obj_Field_Node) -> i32 {
	if a.obj_f_count >= MAX_OBJ_FIELDS do return -1
	id := a.obj_f_count
	a.obj_fields[id] = n
	a.obj_f_count += 1
	return id
}

add_arg :: proc "contextless" (a: ^Doc_Arena, n: Arg_Node) -> i32 {
	if a.arg_count >= MAX_ARGS do return -1
	id := a.arg_count
	a.args[id] = n
	a.arg_count += 1
	return id
}

add_directive :: proc "contextless" (a: ^Doc_Arena, n: Directive_Node) -> i32 {
	if a.dir_count >= MAX_DIRECTIVES do return -1
	id := a.dir_count
	a.directives[id] = n
	a.dir_count += 1
	return id
}

add_selection :: proc "contextless" (a: ^Doc_Arena, n: Selection_Node) -> i32 {
	if a.sel_count >= MAX_SELECTIONS do return -1
	id := a.sel_count
	a.selections[id] = n
	a.sel_count += 1
	return id
}

add_var_def :: proc "contextless" (a: ^Doc_Arena, n: Var_Def_Node) -> i32 {
	if a.var_count >= MAX_VAR_DEFS do return -1
	id := a.var_count
	a.var_defs[id] = n
	a.var_count += 1
	return id
}

add_def :: proc "contextless" (a: ^Doc_Arena, n: Def_Node) -> i32 {
	if a.def_count >= MAX_DEFS do return -1
	id := a.def_count
	a.defs[id] = n
	a.def_count += 1
	return id
}

add_field_def :: proc "contextless" (a: ^Doc_Arena, n: Field_Def_Node) -> i32 {
	if a.fdef_count >= MAX_FIELD_DEFS do return -1
	id := a.fdef_count
	a.field_defs[id] = n
	a.fdef_count += 1
	return id
}

add_input_val :: proc "contextless" (a: ^Doc_Arena, n: Input_Val_Def) -> i32 {
	if a.ival_count >= MAX_INPUT_VALS do return -1
	id := a.ival_count
	a.input_vals[id] = n
	a.ival_count += 1
	return id
}

add_enum_val :: proc "contextless" (a: ^Doc_Arena, n: Enum_Val_Def) -> i32 {
	if a.eval_count >= MAX_ENUM_VALS do return -1
	id := a.eval_count
	a.enum_vals[id] = n
	a.eval_count += 1
	return id
}

add_span :: proc "contextless" (a: ^Doc_Arena, sp: Span) -> i32 {
	if a.span_count >= MAX_SPANS do return -1
	id := a.span_count
	a.spans[id] = sp
	a.span_count += 1
	return id
}

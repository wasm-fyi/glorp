package css3

Combinator :: enum u8 {
	None = 0,
	Descendant,        // ' '
	Child,             // '>'
	NextSibling,       // '+'
	SubsequentSibling, // '~'
}

AttrOp :: enum u8 {
	Exists = 0,
	Exact,     // =
	Includes,  // ~=
	DashMatch, // |=
	Prefix,    // ^=
	Suffix,    // $=
	Substring, // *=
}

SimpleKind :: enum u8 {
	Type = 0,
	Universal,
	Id,
	Class,
	Attr,
	PseudoFirstChild,
	PseudoLastChild,
	PseudoOnlyChild,
	PseudoEmpty,
	PseudoRoot,
	PseudoNthChild,
	PseudoNthLastChild,
	PseudoIs,
	PseudoWhere,
	PseudoNot,
	PseudoHas,
	PseudoOtherClass,
	PseudoElement,
}

SimpleSelector :: struct {
	kind:          SimpleKind,
	name_start:    u32,
	name_len:      u32,
	val_start:     u32,
	val_len:       u32,
	attr_op:       AttrOp,
	case_insens:   bool,
	nth_a:         i32,
	nth_b:         i32,
	sub_list_idx:  i32, // for :is(), :where(), :not(), :has(), or :nth-child(... of S)
}

CompoundSelector :: struct {
	simple_indices: [16]u16,
	simple_count:   u16,
	combinator:     Combinator, // combinator BEFORE this compound (None for leftmost)
}

ComplexSelector :: struct {
	comp_indices: [16]u16,
	comp_count:   u16,
}

SelectorList :: struct {
	complex_indices: [16]u16,
	complex_count:   u16,
}

Specificity :: struct {
	a: u32, // IDs
	b: u32, // classes, attributes, pseudo-classes
	c: u32, // type selectors, pseudo-elements
}

MAX_TOKENS    :: 512
MAX_SIMPLES   :: 512
MAX_COMPOUNDS :: 256
MAX_COMPLEXES :: 128
MAX_LISTS     :: 128

CssArena :: struct {
	src:         []u8,
	tokens:      [MAX_TOKENS]Token,
	tok_count:   int,
	tok_pos:     int,
	simples:     [MAX_SIMPLES]SimpleSelector,
	simple_cnt:  int,
	compounds:   [MAX_COMPOUNDS]CompoundSelector,
	comp_cnt:    int,
	complexes:   [MAX_COMPLEXES]ComplexSelector,
	complex_cnt: int,
	lists:       [MAX_LISTS]SelectorList,
	list_cnt:    int,
}

arena_reset :: proc(a: ^CssArena, src: []u8) -> bool {
	a.src = src
	a.tok_pos = 0
	a.simple_cnt = 0
	a.comp_cnt = 0
	a.complex_cnt = 0
	a.list_cnt = 0
	cnt, ok := tokenize(src, a.tokens[:])
	a.tok_count = cnt
	return ok
}

spec_max :: proc(x, y: Specificity) -> Specificity {
	if x.a != y.a { return x.a > y.a ? x : y }
	if x.b != y.b { return x.b > y.b ? x : y }
	return x.c >= y.c ? x : y
}

spec_add :: proc(x, y: Specificity) -> Specificity {
	return Specificity{a = x.a + y.a, b = x.b + y.b, c = x.c + y.c}
}

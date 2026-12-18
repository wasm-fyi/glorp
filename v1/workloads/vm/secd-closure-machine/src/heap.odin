package main

CELL_POOL_CAP :: 16384
MAX_TMP_ROOTS :: 128

ValTag :: enum u8 {
	FREE = 0,
	NIL,
	INT,
	BOOL,
	CONS,
	CLOSURE,
	OP,
}

Opcode :: enum u8 {
	OP_NIL = 0,
	OP_LDC,
	OP_LD,
	OP_LDF,
	OP_AP,
	OP_RTN,
	OP_DUM,
	OP_RAP,
	OP_SEL,
	OP_JOIN,
	OP_CONS,
	OP_CAR,
	OP_CDR,
	OP_ATOM,
	OP_NULL,
	OP_EQ,
	OP_ADD,
	OP_SUB,
	OP_MUL,
	OP_DIV,
	OP_MOD,
	OP_LT,
	OP_LE,
	OP_STOP,
}

Cell :: struct {
	tag:    ValTag,
	marked: bool,
	pinned: bool,
	op:     Opcode,
	ival:   i64,
	a:      u32, // car / code / i
	b:      u32, // cdr / env  / j
}

Heap :: struct {
	cells:       [CELL_POOL_CAP]Cell,
	free_head:   u32,
	free_count:  u32,
	tmp_roots:   [MAX_TMP_ROOTS]u32,
	tmp_sp:      int,
	gc_runs:     u64,
	total_alloc: u64,
	total_freed: u64,
	// SECD 4 registers
	reg_s:       u32,
	reg_e:       u32,
	reg_c:       u32,
	reg_d:       u32,
	prog_root:   u32,
}

g_heap: Heap

NIL_IDX :: 0

heap_init :: proc "contextless" (h: ^Heap) {
	h.cells[0] = Cell{tag = .NIL, pinned = true}
	for i in 1 ..< CELL_POOL_CAP {
		h.cells[i] = Cell{
			tag = .FREE,
			a   = u32(i + 1 < CELL_POOL_CAP ? i + 1 : 0),
		}
	}
	h.free_head = 1
	h.free_count = CELL_POOL_CAP - 1
	h.tmp_sp = 0
	h.gc_runs = 0
	h.total_alloc = 0
	h.total_freed = 0
	h.reg_s = NIL_IDX
	h.reg_e = NIL_IDX
	h.reg_c = NIL_IDX
	h.reg_d = NIL_IDX
	h.prog_root = NIL_IDX
}

push_tmp :: proc "contextless" (h: ^Heap, idx: u32) -> u32 {
	if h.tmp_sp < MAX_TMP_ROOTS {
		h.tmp_roots[h.tmp_sp] = idx
		h.tmp_sp += 1
	}
	return idx
}

pop_tmp :: proc "contextless" (h: ^Heap, n: int) {
	h.tmp_sp -= n
	if h.tmp_sp < 0 do h.tmp_sp = 0
}

mark_cell :: proc "contextless" (h: ^Heap, idx: u32) {
	// Iterative mark using explicit stack to avoid deep Wasm call recursion
	stack: [2048]u32
	sp := 0
	if idx != NIL_IDX && idx < CELL_POOL_CAP {
		stack[sp] = idx
		sp += 1
	}
	for sp > 0 {
		sp -= 1
		cur := stack[sp]
		if cur == NIL_IDX || cur >= CELL_POOL_CAP do continue
		c := &h.cells[cur]
		if c.tag == .FREE || c.marked do continue
		c.marked = true
		switch c.tag {
		case .CONS, .CLOSURE:
			if c.a != NIL_IDX && sp < 2047 {
				stack[sp] = c.a
				sp += 1
			}
			if c.b != NIL_IDX && sp < 2047 {
				stack[sp] = c.b
				sp += 1
			}
		case .OP:
			if (c.op == .OP_LDC || c.op == .OP_LDF) && c.a != NIL_IDX && sp < 2047 {
				stack[sp] = c.a
				sp += 1
			} else if c.op == .OP_SEL {
				if c.a != NIL_IDX && sp < 2047 {
					stack[sp] = c.a
					sp += 1
				}
				if c.b != NIL_IDX && sp < 2047 {
					stack[sp] = c.b
					sp += 1
				}
			}
		case .FREE, .NIL, .INT, .BOOL:
		}
	}
}

heap_gc :: proc "contextless" (h: ^Heap) {
	h.gc_runs += 1
	mark_cell(h, h.reg_s)
	mark_cell(h, h.reg_e)
	mark_cell(h, h.reg_c)
	mark_cell(h, h.reg_d)
	mark_cell(h, h.prog_root)
	for i in 0 ..< h.tmp_sp {
		mark_cell(h, h.tmp_roots[i])
	}

	freed: u32 = 0
	for i in 1 ..< CELL_POOL_CAP {
		c := &h.cells[i]
		if c.tag == .FREE do continue
		if c.marked || c.pinned {
			c.marked = false
		} else {
			c.tag = .FREE
			c.a = h.free_head
			h.free_head = u32(i)
			h.free_count += 1
			freed += 1
		}
	}
	h.total_freed += u64(freed)
}

alloc_cell :: proc "contextless" (h: ^Heap, c: Cell) -> (u32, bool) {
	if h.free_head == 0 {
		heap_gc(h)
		if h.free_head == 0 do return 0, false
	}
	idx := h.free_head
	h.free_head = h.cells[idx].a
	h.free_count -= 1
	h.cells[idx] = c
	h.total_alloc += 1
	return idx, true
}

mk_int :: proc "contextless" (h: ^Heap, v: i64) -> u32 {
	idx, _ := alloc_cell(h, Cell{tag = .INT, ival = v})
	return idx
}

mk_bool :: proc "contextless" (h: ^Heap, v: bool) -> u32 {
	idx, _ := alloc_cell(h, Cell{tag = .BOOL, ival = v ? 1 : 0})
	return idx
}

mk_cons :: proc "contextless" (h: ^Heap, car, cdr: u32) -> u32 {
	_ = push_tmp(h, car)
	_ = push_tmp(h, cdr)
	idx, _ := alloc_cell(h, Cell{tag = .CONS, a = car, b = cdr})
	pop_tmp(h, 2)
	return idx
}

mk_closure :: proc "contextless" (h: ^Heap, code, env: u32) -> u32 {
	_ = push_tmp(h, code)
	_ = push_tmp(h, env)
	idx, _ := alloc_cell(h, Cell{tag = .CLOSURE, a = code, b = env})
	pop_tmp(h, 2)
	return idx
}

mk_op :: proc "contextless" (h: ^Heap, op: Opcode, a: u32 = 0, b: u32 = 0) -> u32 {
	if op == .OP_LDC || op == .OP_LDF {
		_ = push_tmp(h, a)
		idx, _ := alloc_cell(h, Cell{tag = .OP, op = op, a = a, b = b})
		pop_tmp(h, 1)
		return idx
	}
	if op == .OP_SEL {
		_ = push_tmp(h, a)
		_ = push_tmp(h, b)
		idx, _ := alloc_cell(h, Cell{tag = .OP, op = op, a = a, b = b})
		pop_tmp(h, 2)
		return idx
	}
	idx, _ := alloc_cell(h, Cell{tag = .OP, op = op, a = a, b = b})
	return idx
}

car_of :: proc "contextless" (h: ^Heap, idx: u32) -> u32 {
	return h.cells[idx].a
}

cdr_of :: proc "contextless" (h: ^Heap, idx: u32) -> u32 {
	return h.cells[idx].b
}

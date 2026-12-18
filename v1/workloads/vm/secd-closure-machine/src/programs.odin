package main

seq :: proc "contextless" (h: ^Heap, ops: []u32) -> u32 {
	c := u32(NIL_IDX)
	for i := len(ops) - 1; i >= 0; i -= 1 {
		c = mk_cons(h, ops[i], c)
	}
	return c
}

// Program 1: letrec fact(n) + fib(m) combined -> fact(10) + fib(16) = 3628800 + 987 = 3629787
// Note: binary ops compute (top op second), so to compute (x - y), push y then push x then OP_SUB.
build_prog_fact_fib :: proc "contextless" (h: ^Heap) -> u32 {
	// fact = fn(n): if n <= 1 then 1 else n * fact(n - 1)
	// inside fact: frame 0 = (n), frame 1 = (fact, fib)
	fact_then := seq(h, {mk_op(h, .OP_LDC, mk_int(h, 1)), mk_op(h, .OP_JOIN)})
	fact_else := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_SUB),        // n - 1
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 0),   // fact
		mk_op(h, .OP_AP),         // fact(n - 1)
		mk_op(h, .OP_LD, 0, 0),   // n
		mk_op(h, .OP_MUL),        // n * fact(n - 1)
		mk_op(h, .OP_JOIN),
	})
	fact_code := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_LE),         // n <= 1
		mk_op(h, .OP_SEL, fact_then, fact_else),
		mk_op(h, .OP_RTN),
	})

	// fib = fn(m): if m <= 1 then m else fib(m - 1) + fib(m - 2)
	fib_then := seq(h, {mk_op(h, .OP_LD, 0, 0), mk_op(h, .OP_JOIN)})
	fib_else := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 2)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_SUB),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 1),   // fib
		mk_op(h, .OP_AP),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_SUB),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 1),   // fib
		mk_op(h, .OP_AP),
		mk_op(h, .OP_ADD),
		mk_op(h, .OP_JOIN),
	})
	fib_code := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_LE),
		mk_op(h, .OP_SEL, fib_then, fib_else),
		mk_op(h, .OP_RTN),
	})

	body := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 16)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 1),   // fib(16)
		mk_op(h, .OP_AP),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 10)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0),   // fact(10)
		mk_op(h, .OP_AP),
		mk_op(h, .OP_ADD),
		mk_op(h, .OP_RTN),
	})

	return seq(h, {
		mk_op(h, .OP_DUM),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDF, fib_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, fact_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, body),
		mk_op(h, .OP_RAP),
		mk_op(h, .OP_STOP),
	})
}

// Program 2: Mutual recursion via DUM/RAP: even(n) and odd(n) -> even(120) && odd(119)
build_prog_mutual :: proc "contextless" (h: ^Heap) -> u32 {
	// even(n): n == 0 ? true : odd(n - 1)
	even_then := seq(h, {mk_op(h, .OP_LDC, mk_bool(h, true)), mk_op(h, .OP_JOIN)})
	even_else := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_SUB),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 1), // odd
		mk_op(h, .OP_AP),
		mk_op(h, .OP_JOIN),
	})
	even_code := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 0)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_EQ),
		mk_op(h, .OP_SEL, even_then, even_else),
		mk_op(h, .OP_RTN),
	})

	// odd(n): n == 0 ? false : even(n - 1)
	odd_then := seq(h, {mk_op(h, .OP_LDC, mk_bool(h, false)), mk_op(h, .OP_JOIN)})
	odd_else := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_SUB),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 0), // even
		mk_op(h, .OP_AP),
		mk_op(h, .OP_JOIN),
	})
	odd_code := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 0)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_EQ),
		mk_op(h, .OP_SEL, odd_then, odd_else),
		mk_op(h, .OP_RTN),
	})

	body := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 119)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 1), // odd(119)
		mk_op(h, .OP_AP),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 120)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0), // even(120)
		mk_op(h, .OP_AP),
		mk_op(h, .OP_EQ),       // true == true -> true
		mk_op(h, .OP_RTN),
	})

	return seq(h, {
		mk_op(h, .OP_DUM),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDF, odd_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, even_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, body),
		mk_op(h, .OP_RAP),
		mk_op(h, .OP_STOP),
	})
}

// Program 3: Higher-order list pipeline: range(1, 24) |> filter(even) |> map(x => x*x) |> foldl(add, 0)
// Frame 0 in body: (range, filter, map, foldl)
build_prog_hof_list :: proc "contextless" (h: ^Heap) -> u32 {
	// range(a, b): if b < a then nil else cons(a, range(a+1, b))
	rng_then := seq(h, {mk_op(h, .OP_NIL), mk_op(h, .OP_JOIN)})
	rng_else := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 1), // b
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0), // a
		mk_op(h, .OP_ADD),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 0), // range
		mk_op(h, .OP_AP),
		mk_op(h, .OP_LD, 0, 0), // a
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_JOIN),
	})
	rng_code := seq(h, {
		mk_op(h, .OP_LD, 0, 0), // a
		mk_op(h, .OP_LD, 0, 1), // b
		mk_op(h, .OP_LT),       // b < a
		mk_op(h, .OP_SEL, rng_then, rng_else),
		mk_op(h, .OP_RTN),
	})

	// filter(p, xs): null(xs) ? nil : (p(car(xs)) ? cons(car(xs), filter(p, cdr(xs))) : filter(p, cdr(xs)))
	flt_null := seq(h, {mk_op(h, .OP_NIL), mk_op(h, .OP_JOIN)})
	flt_keep := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_CDR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 1), // filter
		mk_op(h, .OP_AP),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_CAR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_JOIN),
	})
	flt_skip := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_CDR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 1), // filter
		mk_op(h, .OP_AP),
		mk_op(h, .OP_JOIN),
	})
	flt_nonempty := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_CAR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0), // p
		mk_op(h, .OP_AP),
		mk_op(h, .OP_SEL, flt_keep, flt_skip),
		mk_op(h, .OP_JOIN),
	})
	flt_code := seq(h, {
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_NULL),
		mk_op(h, .OP_SEL, flt_null, flt_nonempty),
		mk_op(h, .OP_RTN),
	})

	// map(f, xs): null(xs) ? nil : cons(f(car(xs)), map(f, cdr(xs)))
	map_null := seq(h, {mk_op(h, .OP_NIL), mk_op(h, .OP_JOIN)})
	map_cons := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_CDR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 2), // map
		mk_op(h, .OP_AP),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_CAR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0), // f
		mk_op(h, .OP_AP),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_JOIN),
	})
	map_code := seq(h, {
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_NULL),
		mk_op(h, .OP_SEL, map_null, map_cons),
		mk_op(h, .OP_RTN),
	})

	// foldl(op, acc, xs): null(xs) ? acc : foldl(op, op(acc, car(xs)), cdr(xs))
	fld_null := seq(h, {mk_op(h, .OP_LD, 0, 1), mk_op(h, .OP_JOIN)})
	fld_step := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 2),
		mk_op(h, .OP_CDR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LD, 0, 2),
		mk_op(h, .OP_CAR),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0), // op
		mk_op(h, .OP_AP),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 3), // foldl
		mk_op(h, .OP_AP),
		mk_op(h, .OP_JOIN),
	})
	fld_code := seq(h, {
		mk_op(h, .OP_LD, 0, 2),
		mk_op(h, .OP_NULL),
		mk_op(h, .OP_SEL, fld_null, fld_step),
		mk_op(h, .OP_RTN),
	})

	// Helper closures: is_even(x) = (x % 2) == 0; sq(x) = x * x; add2(a, b) = a + b
	is_even := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 0)),
		mk_op(h, .OP_LDC, mk_int(h, 2)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_MOD),
		mk_op(h, .OP_EQ),
		mk_op(h, .OP_RTN),
	})
	sq := seq(h, {
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_MUL),
		mk_op(h, .OP_RTN),
	})
	add2 := seq(h, {
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_ADD),
		mk_op(h, .OP_RTN),
	})

	// body: foldl(add2, 0, map(sq, filter(is_even, range(1, 24))))
	body := seq(h, {
		mk_op(h, .OP_NIL),
		// arg 3: map(...)
		mk_op(h, .OP_NIL),
		// arg 2 to map: filter(...)
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 24)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0), // range(1, 24)
		mk_op(h, .OP_AP),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, is_even),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 1), // filter
		mk_op(h, .OP_AP),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, sq),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 2), // map
		mk_op(h, .OP_AP),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDC, mk_int(h, 0)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, add2),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 3), // foldl
		mk_op(h, .OP_AP),
		mk_op(h, .OP_RTN),
	})

	return seq(h, {
		mk_op(h, .OP_DUM),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDF, fld_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, map_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, flt_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, rng_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, body),
		mk_op(h, .OP_RAP),
		mk_op(h, .OP_STOP),
	})
}

// Program 4: Ackermann A(3, 4) = 125 (stresses deep Dump/Control/GC)
build_prog_ackermann :: proc "contextless" (h: ^Heap) -> u32 {
	// ack(m, n): if m == 0 then n + 1 else if n == 0 then ack(m - 1, 1) else ack(m - 1, ack(m, n - 1))
	ack_m0 := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_ADD),
		mk_op(h, .OP_JOIN),
	})
	ack_n0 := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_SUB),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 0), // ack
		mk_op(h, .OP_AP),
		mk_op(h, .OP_JOIN),
	})
	ack_rec := seq(h, {
		mk_op(h, .OP_NIL),
		// inner: ack(m, n - 1)
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_SUB),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 0),
		mk_op(h, .OP_AP),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDC, mk_int(h, 1)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_SUB),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 1, 0),
		mk_op(h, .OP_AP),
		mk_op(h, .OP_JOIN),
	})
	ack_m_nz := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 0)),
		mk_op(h, .OP_LD, 0, 1),
		mk_op(h, .OP_EQ),
		mk_op(h, .OP_SEL, ack_n0, ack_rec),
		mk_op(h, .OP_JOIN),
	})
	ack_code := seq(h, {
		mk_op(h, .OP_LDC, mk_int(h, 0)),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_EQ),
		mk_op(h, .OP_SEL, ack_m0, ack_m_nz),
		mk_op(h, .OP_RTN),
	})

	body := seq(h, {
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDC, mk_int(h, 4)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDC, mk_int(h, 3)),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LD, 0, 0),
		mk_op(h, .OP_AP),
		mk_op(h, .OP_RTN),
	})

	return seq(h, {
		mk_op(h, .OP_DUM),
		mk_op(h, .OP_NIL),
		mk_op(h, .OP_LDF, ack_code),
		mk_op(h, .OP_CONS),
		mk_op(h, .OP_LDF, body),
		mk_op(h, .OP_RAP),
		mk_op(h, .OP_STOP),
	})
}

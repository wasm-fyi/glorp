const std = @import("std");
const ast = @import("ast.zig");

pub const ExpectedOutcome = enum {
    ok,
    occurs_check,
    type_mismatch,
    unbound_var,
};

pub const TestCase = struct {
    root: ast.ExprId,
    expected: ExpectedOutcome,
};

const S = struct {
    const x: u32 = 1;
    const y: u32 = 2;
    const z: u32 = 3;
    const f: u32 = 4;
    const g: u32 = 5;
    const h: u32 = 6;
    const id: u32 = 7;
    const k_comb: u32 = 8;
    const s_comb: u32 = 9;
    const comp: u32 = 10;
    const map: u32 = 11;
    const foldl: u32 = 12;
    const filter: u32 = 13;
    const zip: u32 = 14;
    const rev: u32 = 15;
    const acc: u32 = 16;
    const xs: u32 = 17;
    const ys: u32 = 18;
    const p: u32 = 19;
    const n: u32 = 20;
    const opt: u32 = 21;
    const opt_map: u32 = 22;
    const dup: u32 = 23;
    const f1: u32 = 24;
    const f2: u32 = 25;
    const f3: u32 = 26;
    const f4: u32 = 27;
    const unknown: u32 = 999;
};

fn buildMapDef(a: *ast.ExprArena, alloc: std.mem.Allocator) !ast.ExprId {
    // \f. \xs. if is_nil(xs) then nil else cons(f(head(xs)), map(f)(tail(xs)))
    const nil_e = try a.add(alloc, .nil);
    const is_n = try a.add(alloc, .{ .is_nil = try a.v(alloc, S.xs) });
    const hd = try a.add(alloc, .{ .head = try a.v(alloc, S.xs) });
    const tl = try a.add(alloc, .{ .tail = try a.v(alloc, S.xs) });
    const fhd = try a.app(alloc, try a.v(alloc, S.f), hd);
    const rec = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.map), try a.v(alloc, S.f)), tl);
    const cns = try a.add(alloc, .{ .cons = .{ .head = fhd, .tail = rec } });
    return try a.lam(alloc, S.f, try a.lam(alloc, S.xs, try a.ifE(alloc, is_n, nil_e, cns)));
}

fn buildFoldlDef(a: *ast.ExprArena, alloc: std.mem.Allocator) !ast.ExprId {
    // \f. \acc. \xs. if is_nil(xs) then acc else foldl(f)(f(acc)(head(xs)))(tail(xs))
    const is_n = try a.add(alloc, .{ .is_nil = try a.v(alloc, S.xs) });
    const hd = try a.add(alloc, .{ .head = try a.v(alloc, S.xs) });
    const tl = try a.add(alloc, .{ .tail = try a.v(alloc, S.xs) });
    const facc = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.f), try a.v(alloc, S.acc)), hd);
    const rec = try a.app(alloc, try a.app(alloc, try a.app(alloc, try a.v(alloc, S.foldl), try a.v(alloc, S.f)), facc), tl);
    return try a.lam(alloc, S.f, try a.lam(alloc, S.acc, try a.lam(alloc, S.xs, try a.ifE(alloc, is_n, try a.v(alloc, S.acc), rec))));
}

fn buildZipDef(a: *ast.ExprArena, alloc: std.mem.Allocator) !ast.ExprId {
    // \xs. \ys. if is_nil(xs) then nil else if is_nil(ys) then nil else cons(pair(head(xs), head(ys)), zip(tail(xs))(tail(ys)))
    const nil1 = try a.add(alloc, .nil);
    const nil2 = try a.add(alloc, .nil);
    const isn1 = try a.add(alloc, .{ .is_nil = try a.v(alloc, S.xs) });
    const isn2 = try a.add(alloc, .{ .is_nil = try a.v(alloc, S.ys) });
    const hx = try a.add(alloc, .{ .head = try a.v(alloc, S.xs) });
    const hy = try a.add(alloc, .{ .head = try a.v(alloc, S.ys) });
    const tx = try a.add(alloc, .{ .tail = try a.v(alloc, S.xs) });
    const ty = try a.add(alloc, .{ .tail = try a.v(alloc, S.ys) });
    const rec = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.zip), tx), ty);
    const cns = try a.add(alloc, .{ .cons = .{ .head = try a.pair(alloc, hx, hy), .tail = rec } });
    return try a.lam(alloc, S.xs, try a.lam(alloc, S.ys, try a.ifE(alloc, isn1, nil1, try a.ifE(alloc, isn2, nil2, cns))));
}

pub fn buildSuite(a: *ast.ExprArena, alloc: std.mem.Allocator) ![]const TestCase {
    var list: std.ArrayListUnmanaged(TestCase) = .empty;

    // 1. S combinator: \x.\y.\z. (x z) (y z)
    {
        const xz = try a.app(alloc, try a.v(alloc, S.x), try a.v(alloc, S.z));
        const yz = try a.app(alloc, try a.v(alloc, S.y), try a.v(alloc, S.z));
        const s_e = try a.lam(alloc, S.x, try a.lam(alloc, S.y, try a.lam(alloc, S.z, try a.app(alloc, xz, yz))));
        try list.append(alloc, .{ .root = s_e, .expected = .ok });
    }

    // 2. K combinator + compose: \f.\g.\x. f (g x)
    {
        const gx = try a.app(alloc, try a.v(alloc, S.g), try a.v(alloc, S.x));
        const fgx = try a.app(alloc, try a.v(alloc, S.f), gx);
        const comp_e = try a.lam(alloc, S.f, try a.lam(alloc, S.g, try a.lam(alloc, S.x, fgx)));
        try list.append(alloc, .{ .root = comp_e, .expected = .ok });
    }

    // 3. Let-polymorphism classic: let id = \x. x in pair(id(42), id(true))
    {
        const id_lam = try a.lam(alloc, S.x, try a.v(alloc, S.x));
        const p1 = try a.app(alloc, try a.v(alloc, S.id), try a.i(alloc, 42));
        const p2 = try a.app(alloc, try a.v(alloc, S.id), try a.b(alloc, true));
        try list.append(alloc, .{ .root = try a.letBind(alloc, S.id, id_lam, try a.pair(alloc, p1, p2)), .expected = .ok });
    }

    // 4. Polymorphic compose applied to heterogeneous functions
    {
        const comp_e = try a.lam(alloc, S.f, try a.lam(alloc, S.g, try a.lam(alloc, S.x, try a.app(alloc, try a.v(alloc, S.f), try a.app(alloc, try a.v(alloc, S.g), try a.v(alloc, S.x))))));
        const inc = try a.lam(alloc, S.x, try a.bin(alloc, .add, try a.v(alloc, S.x), try a.i(alloc, 1)));
        const is_pos = try a.lam(alloc, S.x, try a.bin(alloc, .lt, try a.i(alloc, 0), try a.v(alloc, S.x)));
        const fn1 = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.comp), is_pos), inc);
        const some_fn = try a.lam(alloc, S.x, try a.add(alloc, .{ .some = try a.v(alloc, S.x) }));
        const fn2 = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.comp), some_fn), is_pos);
        const body = try a.pair(alloc, try a.app(alloc, fn1, try a.i(alloc, 5)), try a.app(alloc, fn2, try a.i(alloc, -1)));
        try list.append(alloc, .{ .root = try a.letBind(alloc, S.comp, comp_e, body), .expected = .ok });
    }

    // 5. Polymorphic letrec map used twice at Int->Bool and (Int,Bool)->Int!
    {
        const map_def = try buildMapDef(a, alloc);
        const int_list = try a.add(alloc, .{ .cons = .{ .head = try a.i(alloc, 1), .tail = try a.add(alloc, .{ .cons = .{ .head = try a.i(alloc, 2), .tail = try a.add(alloc, .nil) } }) } });
        const to_bool = try a.lam(alloc, S.x, try a.bin(alloc, .eq, try a.v(alloc, S.x), try a.i(alloc, 1)));
        const mapped_bools = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.map), to_bool), int_list);
        const opt_list = try a.add(alloc, .{ .cons = .{ .head = try a.add(alloc, .{ .some = try a.i(alloc, 9) }), .tail = try a.add(alloc, .nil) } });
        const unpack_opt = try a.lam(alloc, S.opt, try a.add(alloc, .{ .match_opt = .{
            .scrut = try a.v(alloc, S.opt),
            .none_e = try a.i(alloc, 0),
            .some_sym = S.n,
            .some_e = try a.v(alloc, S.n),
        } }));
        const mapped_ints = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.map), unpack_opt), opt_list);
        const prog = try a.letRec(alloc, S.map, map_def, try a.pair(alloc, mapped_bools, mapped_ints));
        try list.append(alloc, .{ .root = prog, .expected = .ok });
    }

    // 6. Polymorphic foldl + zip pipeline
    {
        const foldl_def = try buildFoldlDef(a, alloc);
        const zip_def = try buildZipDef(a, alloc);
        const l1 = try a.add(alloc, .{ .cons = .{ .head = try a.i(alloc, 10), .tail = try a.add(alloc, .nil) } });
        const l2 = try a.add(alloc, .{ .cons = .{ .head = try a.b(alloc, false), .tail = try a.add(alloc, .nil) } });
        const zipped = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.zip), l1), l2);
        const folder = try a.lam(alloc, S.acc, try a.lam(alloc, S.p, try a.ifE(alloc, try a.add(alloc, .{ .snd = try a.v(alloc, S.p) }), try a.bin(alloc, .add, try a.v(alloc, S.acc), try a.add(alloc, .{ .fst = try a.v(alloc, S.p) })), try a.v(alloc, S.acc))));
        const folded = try a.app(alloc, try a.app(alloc, try a.app(alloc, try a.v(alloc, S.foldl), folder), try a.i(alloc, 0)), zipped);
        const prog = try a.letRec(alloc, S.zip, zip_def, try a.letRec(alloc, S.foldl, foldl_def, folded));
        try list.append(alloc, .{ .root = prog, .expected = .ok });
    }

    // 7. Nested Mairson-style let-polymorphism (4 levels of pair duplication: 2^4 = 16-tuple!)
    {
        const dup_e = try a.lam(alloc, S.x, try a.pair(alloc, try a.v(alloc, S.x), try a.v(alloc, S.x)));
        const d1 = try a.lam(alloc, S.x, try a.app(alloc, try a.v(alloc, S.dup), try a.app(alloc, try a.v(alloc, S.dup), try a.v(alloc, S.x))));
        const d2 = try a.lam(alloc, S.x, try a.app(alloc, try a.v(alloc, S.f1), try a.app(alloc, try a.v(alloc, S.f1), try a.v(alloc, S.x))));
        const d3 = try a.lam(alloc, S.x, try a.app(alloc, try a.v(alloc, S.f2), try a.app(alloc, try a.v(alloc, S.f2), try a.v(alloc, S.x))));
        const body = try a.app(alloc, try a.v(alloc, S.f3), try a.i(alloc, 7));
        const prog = try a.letBind(alloc, S.dup, dup_e, try a.letBind(alloc, S.f1, d1, try a.letBind(alloc, S.f2, d2, try a.letBind(alloc, S.f3, d3, body))));
        try list.append(alloc, .{ .root = prog, .expected = .ok });
    }

    // 8. Polymorphic Option.map combinator + filter on List
    {
        const omap = try a.lam(alloc, S.f, try a.lam(alloc, S.opt, try a.add(alloc, .{ .match_opt = .{
            .scrut = try a.v(alloc, S.opt),
            .none_e = try a.add(alloc, .none),
            .some_sym = S.x,
            .some_e = try a.add(alloc, .{ .some = try a.app(alloc, try a.v(alloc, S.f), try a.v(alloc, S.x)) }),
        } })));
        const o1 = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.opt_map), try a.lam(alloc, S.x, try a.bin(alloc, .mul, try a.v(alloc, S.x), try a.i(alloc, 2)))), try a.add(alloc, .{ .some = try a.i(alloc, 3) }));
        const o2 = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.opt_map), try a.lam(alloc, S.x, try a.ifE(alloc, try a.v(alloc, S.x), try a.i(alloc, 1), try a.i(alloc, 0)))), try a.add(alloc, .none));
        try list.append(alloc, .{ .root = try a.letBind(alloc, S.opt_map, omap, try a.pair(alloc, o1, o2)), .expected = .ok });
    }

    // 9..24: Parameterized higher-order let-polymorphic & recursive combinators
    for (0..16) |idx| {
        const s_e = try a.lam(alloc, S.x, try a.lam(alloc, S.y, try a.lam(alloc, S.z, try a.app(alloc, try a.app(alloc, try a.v(alloc, S.x), try a.v(alloc, S.z)), try a.app(alloc, try a.v(alloc, S.y), try a.v(alloc, S.z))))));
        const k_e = try a.lam(alloc, S.x, try a.lam(alloc, S.y, try a.v(alloc, S.x)));
        const foldl_def = try buildFoldlDef(a, alloc);
        const map_def = try buildMapDef(a, alloc);
        var xs_e = try a.add(alloc, .nil);
        for (0..(idx % 4 + 1)) |m| {
            xs_e = try a.add(alloc, .{ .cons = .{ .head = try a.i(alloc, @intCast(m + idx)), .tail = xs_e } });
        }
        const f_int = try a.lam(alloc, S.x, try a.bin(alloc, .add, try a.v(alloc, S.x), try a.i(alloc, @intCast(idx + 1))));
        const mapped = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.map), f_int), xs_e);
        const sum_fn = try a.lam(alloc, S.acc, try a.lam(alloc, S.x, try a.bin(alloc, .add, try a.v(alloc, S.acc), try a.v(alloc, S.x))));
        const summed = try a.app(alloc, try a.app(alloc, try a.app(alloc, try a.v(alloc, S.foldl), sum_fn), try a.i(alloc, 0)), mapped);
        // Combine with S K K id
        const skk = try a.app(alloc, try a.app(alloc, try a.v(alloc, S.s_comb), try a.v(alloc, S.k_comb)), try a.v(alloc, S.k_comb));
        const res = try a.pair(alloc, try a.app(alloc, skk, summed), try a.app(alloc, skk, try a.b(alloc, (idx & 1) == 0)));
        const p_all = try a.letBind(alloc, S.s_comb, s_e, try a.letBind(alloc, S.k_comb, k_e, try a.letRec(alloc, S.map, map_def, try a.letRec(alloc, S.foldl, foldl_def, res))));
        try list.append(alloc, .{ .root = p_all, .expected = .ok });
    }

    // 25..32: Negative tests (OccursCheck, TypeMismatch, UnboundVar)
    // 25. Self-application \x. x x -> OccursCheck
    try list.append(alloc, .{
        .root = try a.lam(alloc, S.x, try a.app(alloc, try a.v(alloc, S.x), try a.v(alloc, S.x))),
        .expected = .occurs_check,
    });
    // 26. Y-combinator \f. (\x. f (x x)) (\x. f (x x)) -> OccursCheck
    {
        const xx = try a.app(alloc, try a.v(alloc, S.x), try a.v(alloc, S.x));
        const half = try a.lam(alloc, S.x, try a.app(alloc, try a.v(alloc, S.f), xx));
        const y_comb = try a.lam(alloc, S.f, try a.app(alloc, half, half));
        try list.append(alloc, .{ .root = y_comb, .expected = .occurs_check });
    }
    // 27. Cyclic list construction letrec x = cons 1 x in x -> OK! Wait: x = cons 1 x HAS type List Int (not cyclic type)!
    // Whereas \x. cons x x -> OccursCheck! (a = List a)
    try list.append(alloc, .{
        .root = try a.lam(alloc, S.x, try a.add(alloc, .{ .cons = .{ .head = try a.v(alloc, S.x), .tail = try a.v(alloc, S.x) } })),
        .expected = .occurs_check,
    });
    // 28. Cyclic pair \x. pair x (fst x) -> OK! (x : (a, b), fst x : a -> (a, b) -> ((a,b), a) -> NO cycle!)
    // Cyclic pair via unify: \x. let f = \y. if true then x else pair y y in f x -> OccursCheck!
    {
        const cyc = try a.lam(alloc, S.x, try a.letBind(alloc, S.f, try a.lam(alloc, S.y, try a.ifE(alloc, try a.b(alloc, true), try a.v(alloc, S.x), try a.pair(alloc, try a.v(alloc, S.y), try a.v(alloc, S.y)))), try a.app(alloc, try a.v(alloc, S.f), try a.v(alloc, S.x))));
        try list.append(alloc, .{ .root = cyc, .expected = .occurs_check });
    }
    // 29. TypeMismatch: 1 + true
    try list.append(alloc, .{
        .root = try a.bin(alloc, .add, try a.i(alloc, 1), try a.b(alloc, true)),
        .expected = .type_mismatch,
    });
    // 30. TypeMismatch: heterogeneous list cons(1, cons(true, nil))
    try list.append(alloc, .{
        .root = try a.add(alloc, .{ .cons = .{ .head = try a.i(alloc, 1), .tail = try a.add(alloc, .{ .cons = .{ .head = try a.b(alloc, true), .tail = try a.add(alloc, .nil) } }) } }),
        .expected = .type_mismatch,
    });
    // 31. TypeMismatch: if 1 then true else false
    try list.append(alloc, .{
        .root = try a.ifE(alloc, try a.i(alloc, 1), try a.b(alloc, true), try a.b(alloc, false)),
        .expected = .type_mismatch,
    });
    // 32. UnboundVar
    try list.append(alloc, .{
        .root = try a.v(alloc, S.unknown),
        .expected = .unbound_var,
    });

    return try list.toOwnedSlice(alloc);
}

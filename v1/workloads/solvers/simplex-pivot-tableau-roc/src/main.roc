app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I64), U64 -> I64
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I64), U64, I64 -> List(I64)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

# 4 rows x 7 cols fixed-point (scale 1024) simplex tableau:
# rows 0..2: constraints, row 3: objective; cols 0..2: vars, 3..5: slacks, 6: RHS
find_enter_col : List(I64), I32, I32, I64 -> I32
find_enter_col = |tab, col, best_col, best_val|
    if col >= 6 {
        best_col
    } else {
        v = get_i(tab, (3 * 7 + col).to_u64_wrap())
        if v < best_val {
            find_enter_col(tab, col + 1, col, v)
        } else {
            find_enter_col(tab, col + 1, best_col, best_val)
        }
    }

find_leave_row : List(I64), I32, I32, I32, I64 -> I32
find_leave_row = |tab, col, row, best_row, best_ratio|
    if row >= 3 {
        best_row
    } else {
        a = get_i(tab, (row * 7 + col).to_u64_wrap())
        rhs = get_i(tab, (row * 7 + 6).to_u64_wrap())
        if a > 16 {
            ratio = (rhs * 1024) // a
            if ratio >= 0 and ratio < best_ratio {
                find_leave_row(tab, col, row + 1, row, ratio)
            } else {
                find_leave_row(tab, col, row + 1, best_row, best_ratio)
            }
        } else {
            find_leave_row(tab, col, row + 1, best_row, best_ratio)
        }
    }

norm_pivot_row : List(I64), I32, I32, I64 -> List(I64)
norm_pivot_row = |tab, prow, col, piv|
    if col >= 7 {
        tab
    } else {
        idx = (prow * 7 + col).to_u64_wrap()
        nv = (get_i(tab, idx) * 1024) // piv
        norm_pivot_row(set_i(tab, idx, nv), prow, col + 1, piv)
    }

elim_row_cols : List(I64), I32, I32, I32, I64 -> List(I64)
elim_row_cols = |tab, row, prow, col, factor|
    if col >= 7 {
        tab
    } else {
        r_idx = (row * 7 + col).to_u64_wrap()
        p_idx = (prow * 7 + col).to_u64_wrap()
        nv = get_i(tab, r_idx) - (factor * get_i(tab, p_idx)) // 1024
        elim_row_cols(set_i(tab, r_idx, nv), row, prow, col + 1, factor)
    }

elim_other_rows : List(I64), I32, I32, I32 -> List(I64)
elim_other_rows = |tab, prow, pcol, row|
    if row >= 4 {
        tab
    } else if row == prow {
        elim_other_rows(tab, prow, pcol, row + 1)
    } else {
        factor = get_i(tab, (row * 7 + pcol).to_u64_wrap())
        tab2 = elim_row_cols(tab, row, prow, 0, factor)
        elim_other_rows(tab2, prow, pcol, row + 1)
    }

simplex_iter : List(I64), I32 -> List(I64)
simplex_iter = |tab, iter|
    if iter >= 10 {
        tab
    } else {
        pcol = find_enter_col(tab, 0, -1, -4)
        if pcol < 0 {
            tab
        } else {
            prow = find_leave_row(tab, pcol, 0, -1, 1000000000)
            if prow < 0 {
                tab
            } else {
                piv = get_i(tab, (prow * 7 + pcol).to_u64_wrap())
                t1 = norm_pivot_row(tab, prow, 0, piv)
                t2 = elim_other_rows(t1, prow, pcol, 0)
                simplex_iter(t2, iter + 1)
            }
        }
    }

make_lp : I32 -> List(I64)
make_lp = |k| {
    s = 1024
    a00 = (2 + k % 3).to_i64() * s
    a01 = (1 + (k + 1) % 3).to_i64() * s
    a02 = (1 + (k + 2) % 2).to_i64() * s
    b0 = (24 + k * 3).to_i64() * s

    a10 = (1 + (k * 2) % 3).to_i64() * s
    a11 = (3 + k % 2).to_i64() * s
    a12 = (2 + (k + 1) % 3).to_i64() * s
    b1 = (30 + k * 2).to_i64() * s

    a20 = (1 + k % 2).to_i64() * s
    a21 = (2 + k % 3).to_i64() * s
    a22 = (3 + (k * 2) % 2).to_i64() * s
    b2 = (28 + k * 4).to_i64() * s

    c0 = -((5 + k % 4).to_i64() * s)
    c1 = -((4 + (k + 2) % 5).to_i64() * s)
    c2 = -((6 + (k + 1) % 3).to_i64() * s)
    [
        a00, a01, a02, s, 0, 0, b0,
        a10, a11, a12, 0, s, 0, b1,
        a20, a21, a22, 0, 0, s, b2,
        c0,  c1,  c2,  0, 0, 0, 0,
    ]
}

run_lps : I32, I32 -> I32
run_lps = |k, acc|
    if k >= 20 {
        acc
    } else {
        solved = simplex_iter(make_lp(k), 0)
        obj = (get_i(solved, 27) % mod_val.to_i64()).to_i32_wrap()
        rhs0 = (get_i(solved, 6) % 65536).to_i32_wrap()
        run_lps(k + 1, norm_mod(acc * 31 + obj + rhs0))
    }

main! = || run_lps(0, 103)

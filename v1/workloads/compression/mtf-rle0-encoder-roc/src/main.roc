app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

init_table : U64, U64, List(I32) -> List(I32)
init_table = |i, n, xs|
    if i >= n { xs } else { init_table(i + 1, n, List.append(xs, U64.to_i32_wrap(i))) }

find_sym : U64, I32, List(I32) -> U64
find_sym = |i, sym, tbl|
    if i >= 64 {
        0
    } else if get_i(tbl, i) == sym {
        i
    } else {
        find_sym(i + 1, sym, tbl)
    }

# Shift tbl[0..pos-1] right by 1 and put sym at index 0
move_front : U64, I32, List(I32) -> List(I32)
move_front = |j, sym, tbl|
    if j == 0 {
        set_i(tbl, 0, sym)
    } else {
        move_front(j - 1, sym, set_i(tbl, j, get_i(tbl, j - 1)))
    }

# Bijective RLE0 (RUNA=0, RUNB=1): encode positive zero-run length into hash
emit_rle0 : I32, I32 -> I32
emit_rle0 = |run, acc|
    if run <= 0 {
        acc
    } else {
        bit = (run - 1) % 2
        next_run = (run - 1) // 2
        emit_rle0(next_run, (acc * 31 + bit + 1) % 16777213)
    }

# Stream skewed bytes through MTF + bijective RLE0
encode_stream : I32, I32, I32, List(I32), I32, I32 -> I32
encode_stream = |i, n, seed, tbl, zrun, acc|
    if i >= n {
        emit_rle0(zrun, acc)
    } else {
        ns = (seed * 173 + 61) % 1009
        # Skewed distribution with repeated symbols to create zero runs after MTF
        sym = if (ns % 5) < 3 {
            (i // 8) % 6
        } else if (ns % 7) < 4 {
            ns % 12
        } else {
            ns % 64
        }
        pos = find_sym(0, sym, tbl)
        tbl2 = if pos == 0 { tbl } else { move_front(pos, sym, tbl) }
        if pos == 0 {
            encode_stream(i + 1, n, ns, tbl2, zrun + 1, acc)
        } else {
            acc1 = emit_rle0(zrun, acc)
            # Non-zero MTF rank shifted by +2 (since 0=RUNA, 1=RUNB)
            acc2 = (acc1 * 31 + U64.to_i32_wrap(pos) + 2) % 16777213
            encode_stream(i + 1, n, ns, tbl2, 0, acc2)
        }
    }

main! = || {
    tbl = init_table(0, 64, [])
    encode_stream(0, 500, 37, tbl, 0, 17) % 16777213
}

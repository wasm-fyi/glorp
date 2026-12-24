app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

append_int : I32, List(I32) -> List(I32)
append_int = |n, buf| {
    b0 = if n < 0 { List.append(buf, 45) } else { buf }
    v = if n < 0 { 0 - n } else { n }
    d2 = (v // 100) % 10
    d1 = (v // 10) % 10
    d0 = v % 10
    List.append(List.append(List.append(b0, 48 + d2), 48 + d1), 48 + d0)
}

# Build synthetic JSON array of nested arrays: [[123,-456],[789,-12],...]
build_json : U64, U64, List(I32) -> List(I32)
build_json = |i, n, buf|
    if i >= n {
        List.append(buf, 93)
    } else {
        b0 = if i == 0 { List.append(buf, 91) } else { List.append(buf, 44) }
        a = ((i * 73 + 111) % 899 + 100).to_i32_wrap()
        b = 0 - (((i * 59 + 137) % 899 + 100).to_i32_wrap())
        b1 = List.append(b0, 91)
        b2 = List.append(append_int(a, b1), 44)
        b3 = List.append(append_int(b, b2), 93)
        build_json(i + 1, n, b3)
    }

parse_digits : List(I32), U64, I32 -> (U64, I32)
parse_digits = |buf, pos, val|
    if pos >= List.len(buf) {
        (pos, val)
    } else {
        ch = get_i32(buf, pos)
        if ch >= 48 and ch <= 57 {
            parse_digits(buf, pos + 1, val * 10 + (ch - 48))
        } else {
            (pos, val)
        }
    }

lex_json : List(I32), U64, I32, I32, I32 -> I32
lex_json = |buf, pos, depth, max_d, acc|
    if pos >= List.len(buf) {
        mod_p(acc * 37 + max_d * 19 + (if depth == 0 { 1 } else { 0 }))
    } else {
        ch = get_i32(buf, pos)
        if ch == 91 or ch == 123 {
            nd = depth + 1
            nm = if nd > max_d { nd } else { max_d }
            lex_json(buf, pos + 1, nd, nm, mod_p(acc * 13 + nd))
        } else if ch == 93 or ch == 125 {
            lex_json(buf, pos + 1, depth - 1, max_d, mod_p(acc * 13 + depth))
        } else if ch == 45 {
            (npos, v) = parse_digits(buf, pos + 1, 0)
            lex_json(buf, npos, depth, max_d, mod_p(acc * 31 + (0 - v)))
        } else if ch >= 48 and ch <= 57 {
            (npos, v) = parse_digits(buf, pos, 0)
            lex_json(buf, npos, depth, max_d, mod_p(acc * 31 + v))
        } else {
            lex_json(buf, pos + 1, depth, max_d, acc)
        }
    }

main! : () => I32
main! = || {
    buf = build_json(0, 180, [])
    lex_json(buf, 0, 0, 0, 0)
}

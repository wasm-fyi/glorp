app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Build synthetic INI buffer: [sX]\n;comment\nkY = vZ\n
build_ini : U64, U64, List(I32) -> List(I32)
build_ini = |s, n, buf|
    if s >= n {
        buf
    } else {
        sc = (97 + (s % 26)).to_i32_wrap()
        kc = (107 + (s % 10)).to_i32_wrap()
        vc = (48 + ((s * 7) % 10)).to_i32_wrap()
        # [s<sc>]\n;c\nk<kc>=<vc><vc>\n
        b1 = List.append(List.append(List.append(List.append(List.append(buf, 91), 115), sc), 93), 10)
        b2 = List.append(List.append(List.append(b1, 59), 99), 10)
        b3 = List.append(List.append(List.append(List.append(List.append(List.append(List.append(b2, 107), kc), 32), 61), 32), vc), 10)
        build_ini(s + 1, n, b3)
    }

skip_to_nl : List(I32), U64 -> U64
skip_to_nl = |buf, pos|
    if pos >= List.len(buf) {
        pos
    } else if get_i32(buf, pos) == 10 {
        pos + 1
    } else {
        skip_to_nl(buf, pos + 1)
    }

scan_until : List(I32), U64, I32, I32 -> (U64, I32)
scan_until = |buf, pos, stop, h|
    if pos >= List.len(buf) {
        (pos, h)
    } else {
        ch = get_i32(buf, pos)
        if ch == stop or ch == 10 {
            (pos + 1, h)
        } else if ch == 32 {
            scan_until(buf, pos + 1, stop, h)
        } else {
            scan_until(buf, pos + 1, stop, mod_p(h * 31 + ch))
        }
    }

lex_ini : List(I32), U64, I32, I32 -> I32
lex_ini = |buf, pos, cur_sec, acc|
    if pos >= List.len(buf) {
        acc
    } else {
        ch = get_i32(buf, pos)
        if ch == 10 or ch == 32 {
            lex_ini(buf, pos + 1, cur_sec, acc)
        } else if ch == 59 or ch == 35 {
            lex_ini(buf, skip_to_nl(buf, pos + 1), cur_sec, acc)
        } else if ch == 91 {
            (npos, sec_h) = scan_until(buf, pos + 1, 93, 1)
            lex_ini(buf, skip_to_nl(buf, npos), sec_h, mod_p(acc * 17 + sec_h))
        } else {
            (p1, kh) = scan_until(buf, pos, 61, 1)
            (p2, vh) = scan_until(buf, p1, 10, 1)
            lex_ini(buf, p2, cur_sec, mod_p(acc * 29 + cur_sec + kh * 7 + vh))
        }
    }

main! : () => I32
main! = || {
    buf = build_ini(0, 160, [])
    lex_ini(buf, 0, 0, 0)
}

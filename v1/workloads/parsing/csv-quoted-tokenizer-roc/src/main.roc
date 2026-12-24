app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# Build synthetic RFC-4180 CSV bytes: "a""b",123,"x,y",456\n
append_digits : I32, List(I32) -> List(I32)
append_digits = |n, buf| {
    d2 = (n // 100) % 10
    d1 = (n // 10) % 10
    d0 = n % 10
    List.append(List.append(List.append(buf, 48 + d2), 48 + d1), 48 + d0)
}

build_csv : U64, U64, List(I32) -> List(I32)
build_csv = |r, n, buf|
    if r >= n {
        buf
    } else {
        v1 = ((r * 37 + 11) % 900 + 100).to_i32_wrap()
        v2 = ((r * 53 + 29) % 900 + 100).to_i32_wrap()
        # "a""b",<v1>,"x,y",<v2>\n
        b1 = List.append(List.append(List.append(List.append(List.append(List.append(List.append(buf, 34), 97), 34), 34), 98), 34), 44)
        b2 = List.append(append_digits(v1, b1), 44)
        b3 = List.append(List.append(List.append(List.append(List.append(List.append(b2, 34), 120), 44), 121), 34), 44)
        b4 = List.append(append_digits(v2, b3), 10)
        build_csv(r + 1, n, b4)
    }

scan_csv : List(I32), U64, Bool, I32, Bool, I32, I32, I32 -> I32
scan_csv = |buf, pos, in_q, cur_num, is_num, fields, rows, acc|
    if pos >= List.len(buf) {
        mod_p(acc * 37 + fields * 13 + rows)
    } else {
        ch = get_i32(buf, pos)
        if in_q {
            if ch == 34 {
                if pos + 1 < List.len(buf) and get_i32(buf, pos + 1) == 34 {
                    scan_csv(buf, pos + 2, True, cur_num, False, fields, rows, mod_p(acc * 17 + 34))
                } else {
                    scan_csv(buf, pos + 1, False, cur_num, False, fields, rows, acc)
                }
            } else {
                scan_csv(buf, pos + 1, True, cur_num, False, fields, rows, mod_p(acc * 17 + ch))
            }
        } else if ch == 34 {
            scan_csv(buf, pos + 1, True, 0, False, fields, rows, acc)
        } else if ch == 44 {
            nacc = if is_num { mod_p(acc * 31 + cur_num) } else { acc }
            scan_csv(buf, pos + 1, False, 0, True, fields + 1, rows, nacc)
        } else if ch == 10 {
            nacc = if is_num { mod_p(acc * 31 + cur_num) } else { acc }
            scan_csv(buf, pos + 1, False, 0, True, fields + 1, rows + 1, nacc)
        } else if ch >= 48 and ch <= 57 {
            scan_csv(buf, pos + 1, False, cur_num * 10 + (ch - 48), is_num, fields, rows, acc)
        } else {
            scan_csv(buf, pos + 1, False, cur_num, False, fields, rows, mod_p(acc * 13 + ch))
        }
    }

main! : () => I32
main! = || {
    buf = build_csv(0, 128, [])
    scan_csv(buf, 0, False, 0, True, 0, 0, 0)
}

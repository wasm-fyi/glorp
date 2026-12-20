module main

__global (
    sides []int
)

fn sheet_page(index int, pages int) int {
    return if index < pages { index + 1 } else { 0 }
}

@[export: 'benchmark']
fn benchmark() int {
    if sides.len == 0 {
        sides = []int{len: 176, init: 0}
    }
    mut digest := 17
    for order in 0 .. 131 {
        page_count := 5 + (order * 47 + order / 7 * 31) % 158
        mut written := 0
        mut start := 0
        for start < page_count {
            left := page_count - start
            max_signature := if order % 5 < 2 { 24 } else { 32 }
            pages := if left < max_signature { left } else { max_signature }
            padded := ((pages + 3) / 4) * 4
            for sheet in 0 .. padded / 4 {
                lo := sheet * 2
                hi := padded - 1 - lo
                a := sheet_page(hi, pages)
                b := sheet_page(lo, pages)
                c := sheet_page(lo + 1, pages)
                d := sheet_page(hi - 1, pages)
                sides[written] = if a == 0 { 0 } else { a + start }
                sides[written + 1] = if b == 0 { 0 } else { b + start }
                if order % 3 == 1 {
                    sides[written + 2] = if d == 0 { 0 } else { d + start }
                    sides[written + 3] = if c == 0 { 0 } else { c + start }
                } else {
                    sides[written + 2] = if c == 0 { 0 } else { c + start }
                    sides[written + 3] = if d == 0 { 0 } else { d + start }
                }
                written += 4
            }
            start += pages
        }
        for side in 0 .. written {
            digest = (digest * 31 + sides[side] * 5 + side % 4) % 16777213
        }
    }
    return digest
}

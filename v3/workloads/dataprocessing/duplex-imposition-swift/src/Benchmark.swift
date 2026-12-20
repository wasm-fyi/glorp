// Ported from glorp’s V implementation. The reference model is in reference.py.
private var sides = InlineArray<176, Int>(repeating: 0)



private func sheet_page(_ index: Int, _ pages: Int) -> Int {
    return if index < pages { index + 1 } else { 0 }
}

private func computeResult() -> Int {
    var digest = 17
    for order in (0)..<(131) {
        let page_count = 5 + (order * 47 + order / 7 * 31) % 158
        var written = 0
        var start = 0
        while start < page_count {
            let left = page_count - start
            let max_signature = if order % 5 < 2 { 24 } else { 32 }
            let pages = if left < max_signature { left } else { max_signature }
            let padded = ((pages + 3) / 4) * 4
            for sheet in (0)..<(padded / 4) {
                let lo = sheet * 2
                let hi = padded - 1 - lo
                let a = sheet_page(hi, pages)
                let b = sheet_page(lo, pages)
                let c = sheet_page(lo + 1, pages)
                let d = sheet_page(hi - 1, pages)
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
        for side in (0)..<(written) {
            digest = (digest * 31 + sides[side] * 5 + side % 4) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}

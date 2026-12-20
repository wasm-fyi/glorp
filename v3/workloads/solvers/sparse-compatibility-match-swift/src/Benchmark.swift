// Ported from glorp’s V implementation. The reference model is in reference.py.
private var links = InlineArray<108, Int>(repeating: 0)
private var assigned = InlineArray<9, Int>(repeating: 0)
private var explored = InlineArray<9, Int>(repeating: 0)



private func augment(_ item: Int, _ tag: Int) -> Bool {
    for crate in (0)..<(9) {
        if links[item * 9 + crate] == 0 || explored[crate] == tag {
            continue
        }
        explored[crate] = tag
        let before = assigned[crate]
        if before == -1 || augment(before, tag) {
            assigned[crate] = item
            return true
        }
    }
    return false
}

private func computeResult() -> Int {
    var digest = 17
    for load in (0)..<(628) {
        for crate in (0)..<(9) {
            assigned[crate] = -1
            explored[crate] = 0
        }
        for item in (0)..<(12) {
            for crate in (0)..<(9) {
                let compatible = (item * 7 + crate * 19 + load * 3 + item * crate) % 43 <
                    6 + (load / 31 + crate) % 12
                links[item * 9 + crate] = if compatible { 1 } else { 0 }
            }
        }
        var placed = 0
        for item in (0)..<(12) {
            if augment(item, item + 1) {
                placed += 1
            }
            digest = (digest * 31 + 7 * placed + item) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}

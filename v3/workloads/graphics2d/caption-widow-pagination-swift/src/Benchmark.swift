// Ported from glorp’s V implementation. The reference model is in reference.py.
private var page_lines = InlineArray<256, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for chapter in (0)..<(47) {
        var page = 0
        var occupied = 0
        let max_lines = 29 + chapter % 12
        for paragraph in (0)..<(150) {
            var lines = 2 + (paragraph * 17 + paragraph / 7 * 29 + chapter * 17) % 52
            while lines > 0 {
                let left = max_lines - occupied
                if left < 2 {
                    page_lines[page] = occupied
                    page += 1
                    occupied = 0
                    continue
                }
                if lines <= left {
                    occupied += lines
                    lines = 0
                } else {
                    let take = if lines - left == 1 { left - 1 } else { left }
                    if take >= 2 {
                        occupied += take
                        lines -= take
                    }
                    page_lines[page] = occupied
                    page += 1
                    occupied = 0
                }
            }
            if occupied > 0 && occupied < max_lines {
                occupied += 1
            }
        }
        page_lines[page] = occupied
        for index in (0)..<(page + 1) {
            digest = (digest * 31 + 13 * page_lines[index] + index) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}

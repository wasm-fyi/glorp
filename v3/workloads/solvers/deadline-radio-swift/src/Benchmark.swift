// Ported from glorp’s V implementation. The reference model is in reference.py.
private var remaining = InlineArray<384, Int>(repeating: 0)
private var due = InlineArray<384, Int>(repeating: 0)



private func computeResult() -> Int {
    var issued = 0
    var completed = 0
    var expired = 0
    var digest = 17
    for tick in (0)..<(980) {
        if tick < 900 && tick % 7 < 2 {
            let bursts = if tick % 47 < 4 { 2 } else { 1 }
            for lane in (0)..<(bursts) {
                remaining[issued] = 1 + (tick * 13 + lane * 3) % 7
                due[issued] = tick + 5 + (tick * 17 + lane * 11) % 46
                issued += 1
            }
        }
        var job = -1
        for i in (0)..<(issued) {
            if remaining[i] > 0 {
                if due[i] < tick {
                    remaining[i] = 0
                    expired += 1
                } else if job < 0 || due[i] < due[job] {
                    job = i
                }
            }
        }
        if job >= 0 {
            remaining[job] -= 1
            if remaining[job] == 0 {
                completed += 1
                digest = (digest * 31 + job * 13 + tick) % 16777213
            }
        }
    }
    return (digest * 31 + completed * 17 + expired * 43) % 16777213
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}

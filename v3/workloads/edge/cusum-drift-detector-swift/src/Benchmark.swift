// Ported from glorp’s V implementation. The reference model is in reference.py.
private var scan = InlineArray<9500, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for probe in (0)..<(31) {
        let calibration = 230 + 7 * probe
        for sample in (0)..<(9500) {
            let regime = (sample / 313 + probe * 7) % 11
            let offset = if regime < 4 { 12 + probe % 7 } else if regime < 7 { -(11 + probe % 7) } else { 0 }
            scan[sample] = calibration + offset + (sample * 17 + probe * 11 + sample / 43 * 13) % 23 - 11
        }
        var upper = 0
        var lower = 0
        var last_report = -40
        for i in (0)..<(9500) {
            let deviation = scan[i] - calibration
            upper += deviation - 4
            lower -= deviation + 4
            if upper < 0 {
                upper = 0
            }
            if lower < 0 {
                lower = 0
            }
            if i - last_report >= 35 && (upper >= 84 || lower >= 84) {
                let direction = if upper > lower { 1 } else { 2 }
                digest = (digest * 31 + i * 3 + 11 * direction + (upper + lower) % 17) % 16777213
                upper = 0
                lower = 0
                last_report = i
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}

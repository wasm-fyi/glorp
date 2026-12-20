// Ported from glorp’s V implementation. The reference model is in reference.py.
private var scan = InlineArray<9500, Int>(repeating: 0)



@_cdecl("benchmark")
public func benchmark() -> Int {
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
        for first in stride(from: 0, to: 9500, by: 4) {
            let readings = SIMD4(Int32(scan[first]), Int32(scan[first+1]),
                Int32(scan[first+2]), Int32(scan[first+3]))
            let positive = readings &- SIMD4(repeating: Int32(calibration + 4))
            let negative = SIMD4(repeating: Int32(calibration - 4)) &- readings
            for lane in 0..<4 {
                let i = first + lane
                upper = max(0, upper + Int(positive[lane]))
                lower = max(0, lower + Int(negative[lane]))
                if i - last_report >= 35 && (upper >= 84 || lower >= 84) {
                    let direction = upper > lower ? 1 : 2
                    digest = (digest * 31 + i * 3 + 11 * direction + (upper + lower) % 17) % 16777213
                    upper = 0
                    lower = 0
                    last_report = i
                }
            }
        }
    }
    return digest
}

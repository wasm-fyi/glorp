// Ported from glorp’s V implementation. The reference model is in reference.py.
private var local_minute = InlineArray<419, Int>(repeating: 0)



private func utc_offset(_ utc: Int, _ spring: Int, _ autumn: Int) -> Int {
    return if utc >= spring && utc < autumn { -240 } else { -300 }
}

private func resolve(_ wall: Int, _ spring: Int, _ autumn: Int, _ take_later: Bool) -> Int {
    let standard = wall + 300
    let daylight = wall + 240
    let standard_ok = standard + utc_offset(standard, spring, autumn) == wall
    let daylight_ok = daylight + utc_offset(daylight, spring, autumn) == wall
    if standard_ok && (!daylight_ok || take_later) {
        return standard
    }
    if daylight_ok {
        return daylight
    }
    return -1
}

private func computeResult() -> Int {
    var digest = 17
    for airport in (0)..<(31) {
        let spring = (65 + airport % 8) * 1440 + 420
        let autumn = (302 + airport % 6) * 1440 + 360
        for season in (0)..<(2) {
            let transition = if season == 0 { spring - 300 } else { autumn - 300 }
            for slot in (0)..<(419) {
                let delta = (slot * 119 + slot / 37 * 31 + airport * 9) % 3201 - 1600
                local_minute[slot] = transition + delta
            }
            for row in (0)..<(419) {
                let time = resolve(local_minute[row], spring, autumn, row % 3 == 0)
                let contribution = if time < 0 { 19 } else { time % 1440 + 73 }
                digest = (digest * 31 + contribution * 3 + row % 17) % 16777213
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}

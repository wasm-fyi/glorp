// Account for runoff from four adjacent catchments over an hourly forecast.
struct Catchments {
    let area: SIMD4<Int32>
    let permeability: SIMD4<Int32>
    let retention: SIMD4<Int32>

    func outlet(rain: Int32, carried: SIMD4<Int32>) -> SIMD4<Int32> {
        let excess = SIMD4(repeating: rain) &- permeability
        let runoff = SIMD4(
            max(excess[0], 0), max(excess[1], 0),
            max(excess[2], 0), max(excess[3], 0)
        )
        let outflow = (runoff &* area) &+ carried &- retention
        return SIMD4(
            max(outflow[0], 0), max(outflow[1], 0),
            max(outflow[2], 0), max(outflow[3], 0)
        )
    }
}

@_cdecl("benchmark")
public func benchmark() -> UInt32 {
    let upstream = Catchments(
        area: SIMD4(120, 52, 95, 75),
        permeability: SIMD4(17, 7, 21, 10),
        retention: SIMD4(500, 130, 440, 800)
    )
    let lower = Catchments(
        area: SIMD4(60, 46, 71, 94),
        permeability: SIMD4(22, 14, 16, 12),
        retention: SIMD4(222, 250, 311, 394)
    )
    var checksum: UInt32 = 23
    for hour: Int32 in 0..<48 {
        let rain = hour < 30 ? (hour * 7) % 53 : (48 - hour)
        let outlet = lower.outlet(rain: rain, carried: upstream.outlet(rain: rain, carried: .zero))
        for lane in 0..<4 {
            checksum = checksum &* 31 &+ UInt32(outlet[lane])
        }
    }
    return checksum
}

struct Basin {
    let area: UInt32
    let infiltration: UInt32
    let retention: UInt32

    func outflow(rainfall: UInt32, upstream: UInt32) -> UInt32 {
        let runoff = area * (rainfall > infiltration ? rainfall - infiltration : 0)
        let incoming = runoff + upstream
        return incoming > retention ? incoming - retention : 0
    }
}

@_cdecl("benchmark")
public func benchmark() -> UInt32 {
    let hillside = Basin(area: 120, infiltration: 17, retention: 500)
    let formerRailYard = Basin(area: 52, infiltration: 7, retention: 130)
    let park = Basin(area: 95, infiltration: 21, retention: 440)
    let estuary = Basin(area: 75, infiltration: 10, retention: 800)
    var checksum: UInt32 = 23
    for hour: UInt32 in 0..<48 {
        let rainfall = hour < 30 ? (hour * 7) % 53 : (48 - hour)
        let north = hillside.outflow(rainfall: rainfall, upstream: 0)
        let east = formerRailYard.outflow(rainfall: rainfall, upstream: 0)
        let south = park.outflow(rainfall: rainfall, upstream: east)
        let outlet = estuary.outflow(rainfall: rainfall, upstream: north + south)
        checksum = checksum &* 31 &+ outlet
    }
    return checksum
}

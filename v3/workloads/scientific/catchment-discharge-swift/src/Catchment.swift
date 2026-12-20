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

@inline(never)
private func summarize(_ hydrograph: UnsafeBufferPointer<UInt32>) -> UInt32 {
    var previous: UInt32 = 0
    var checksum: UInt32 = 23
    for current in hydrograph {
        let change = current > previous ? current - previous : previous - current
        checksum = checksum &* 31 &+ current &+ change
        previous = current
    }
    return checksum
}

@_cdecl("benchmark")
public func benchmark() -> UInt32 {
    let hillside = Basin(area: 120, infiltration: 17, retention: 500)
    let formerRailYard = Basin(area: 52, infiltration: 7, retention: 130)
    let park = Basin(area: 95, infiltration: 21, retention: 440)
    let estuary = Basin(area: 75, infiltration: 10, retention: 800)
    return withUnsafeTemporaryAllocation(of: UInt32.self, capacity: 48) { hydrograph in
        for hour in hydrograph.indices {
            let time = UInt32(hour)
            let rainfall = time < 30 ? (time * 7) % 53 : (48 - time)
            let north = hillside.outflow(rainfall: rainfall, upstream: 0)
            let east = formerRailYard.outflow(rainfall: rainfall, upstream: 0)
            let south = park.outflow(rainfall: rainfall, upstream: east)
            hydrograph[hour] = estuary.outflow(rainfall: rainfall, upstream: north + south)
        }
        return summarize(UnsafeBufferPointer(hydrograph))
    }
}

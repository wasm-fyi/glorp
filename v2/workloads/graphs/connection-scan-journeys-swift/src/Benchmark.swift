@_extern(c, "copy_table")
private func copyWords(_ destination: UnsafeMutableRawPointer, _ source: UnsafeRawPointer, _ count: Int)

private var v_unvisitedLabels = InlineArray<48, Int>(repeating: 8192)
private var v_unvisitedBoardings = InlineArray<48, Int>(repeating: 1024)

private func copyTable(_ destination: inout InlineArray<48, Int>, _ source: inout InlineArray<48, Int>) {
    withUnsafePointer(to: &source) { input in
        withUnsafeMutablePointer(to: &destination) { output in
            copyWords(UnsafeMutableRawPointer(output), UnsafeRawPointer(input), 48)
        }
    }
}

private var v_destination = InlineArray<768, Int>(repeating: 0)
private var v_origin = InlineArray<768, Int>(repeating: 0)
private var v_departure = InlineArray<768, Int>(repeating: 0)
private var v_arrival = InlineArray<768, Int>(repeating: 0)
private var v_labels = InlineArray<48, Int>(repeating: 0)
private var v_boardings = InlineArray<48, Int>(repeating: 0)

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_checksum = 17
    do {
        var v_timetable = 0
        while (v_timetable < 23) {
            defer { v_timetable += 1 }
            do {
                var v_leg = 0
                while (v_leg < 768) {
                    defer { v_leg += 1 }
                    var v_from = ((((v_leg * 13) + (v_timetable * 29)) + ((v_leg / 17) * 7)) % 48)
                    var v_distance = (1 + (((v_leg * 11) + (v_timetable * 5)) % 15))
                    v_origin[v_leg] = v_from
                    v_destination[v_leg] = ((v_from + v_distance) % 48)
                    v_departure[v_leg] = ((v_leg * 3) + ((v_leg + v_timetable) % 3))
                    v_arrival[v_leg] = (((v_departure[v_leg] + 9) + (2 * v_distance)) + (((v_leg * 7) + v_timetable) % 37))
                }
            }
            do {
                var v_query = 0
                while (v_query < 81) {
                    defer { v_query += 1 }
                    copyTable(&v_labels, &v_unvisitedLabels)
                    copyTable(&v_boardings, &v_unvisitedBoardings)
                    var v_source = (((v_query * 13) + (v_timetable * 11)) % 48)
                    var v_start = (((v_query * 29) + (v_timetable * 73)) % 1320)
                    v_labels[v_source] = v_start
                    v_boardings[v_source] = 0
                    do {
                        var v_edge = 0
                        while (v_edge < 768) {
                            defer { v_edge += 1 }
                            var v_from = v_origin[v_edge]
                            var v_to = v_destination[v_edge]
                            var v_walks = ((v_boardings[v_from] > 0) ? (4 + (v_from % 7)) : 0)
                            if ((v_labels[v_from] + v_walks) <= v_departure[v_edge]) {
                                var v_incomingHops = (v_boardings[v_from] + 1)
                                if ((v_arrival[v_edge] < v_labels[v_to]) || ((v_arrival[v_edge] == v_labels[v_to]) && (v_incomingHops < v_boardings[v_to]))) {
                                    v_labels[v_to] = v_arrival[v_edge]
                                    v_boardings[v_to] = v_incomingHops
                                }
                            }
                        }
                    }
                    do {
                        var v_stop = 0
                        while (v_stop < 48) {
                            defer { v_stop += 1 }
                            var v_result = ((v_labels[v_stop] == 8192) ? (41 + v_stop) : ((v_labels[v_stop] - v_start) + (101 * v_boardings[v_stop])))
                            v_checksum = (((31 * v_checksum) + v_result) % 16777213)
                        }
                    }
                }
            }
        }
    }
    return v_checksum
}

module main

__global (
    scan []int
)

@[export: 'benchmark']
fn benchmark() int {
    if scan.len == 0 {
        scan = []int{len: 9500, init: 0}
    }
    mut digest := 17
    for probe in 0 .. 31 {
        calibration := 230 + 7 * probe
        for sample in 0 .. scan.len {
            regime := (sample / 313 + probe * 7) % 11
            offset := if regime < 4 { 12 + probe % 7 } else if regime < 7 { -(11 + probe % 7) } else { 0 }
            scan[sample] = calibration + offset + (sample * 17 + probe * 11 + sample / 43 * 13) % 23 - 11
        }
        mut upper := 0
        mut lower := 0
        mut last_report := -40
        for i in 0 .. scan.len {
            deviation := scan[i] - calibration
            upper += deviation - 4
            lower -= deviation + 4
            if upper < 0 {
                upper = 0
            }
            if lower < 0 {
                lower = 0
            }
            if i - last_report >= 35 && (upper >= 84 || lower >= 84) {
                direction := if upper > lower { 1 } else { 2 }
                digest = (digest * 31 + i * 3 + 11 * direction + (upper + lower) % 17) % 16777213
                upper = 0
                lower = 0
                last_report = i
            }
        }
    }
    return digest
}

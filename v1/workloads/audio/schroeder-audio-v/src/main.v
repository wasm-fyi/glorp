module main

__global (
    long_delay []int
    short_delay []int
    diffusion []int
)

@[export: 'benchmark']
fn benchmark() int {
    if long_delay.len == 0 {
        long_delay = []int{len: 389, init: 0}
        short_delay = []int{len: 233, init: 0}
        diffusion = []int{len: 71, init: 0}
    }
    mut digest := 17
    for mix in 0 .. 19 {
        for i in 0 .. long_delay.len {
            long_delay[i] = 0
        }
        for i in 0 .. short_delay.len {
            short_delay[i] = 0
        }
        for i in 0 .. diffusion.len {
            diffusion[i] = 0
        }
        for sample in 0 .. 4900 {
            phase := (sample * (19 + mix) + sample / 32 * 11) % 511
            mut signal := (phase - 255) * 9
            if sample % 317 < 3 {
                signal += 3390
            }
            first := sample % long_delay.len
            second := sample % short_delay.len
            third := sample % diffusion.len
            delayed_a := long_delay[first]
            delayed_b := short_delay[second]
            delayed_c := diffusion[third]
            long_delay[first] = signal + delayed_a * (23 + mix) / 64
            short_delay[second] = signal + delayed_b * (37 - mix) / 64
            comb := (delayed_a + delayed_b) / 2
            diffusion[third] = comb + delayed_c * 17 / 32
            wet := delayed_c - comb * 17 / 32
            digital := (signal * 3 + wet * 5) / 8
            if sample % 11 == 0 {
                digest = (digest * 31 + digital + 16000) % 16777213
            }
        }
    }
    return digest
}

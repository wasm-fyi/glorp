app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

build_signal : U64, U64, I32, List(I32) -> List(I32)
build_signal = |i, n, seed, acc|
    if i >= n {
        acc
    } else {
        v = (((i.to_i32_wrap() * 37 + seed * 19) % 256) - 128)
        build_signal(i + 1, n, seed, List.append(acc, v))
    }

build_kernels : U64, U64, List(I32) -> List(I32)
build_kernels = |i, n, acc|
    if i >= n {
        acc
    } else {
        tap = (i % 16).to_i32_wrap()
        k = (i // 16).to_i32_wrap()
        w = (((tap * 11 + k * 23 + 7) % 64) - 32)
        build_kernels(i + 1, n, List.append(acc, w))
    }

fir_tap : List(I32), List(I32), U64, U64, U64, I32 -> I32
fir_tap = |sig, kerns, pos, kbase, t, sum|
    if t >= 16 {
        sum
    } else {
        s = get_i32(sig, pos + t)
        w = get_i32(kerns, kbase + t)
        fir_tap(sig, kerns, pos, kbase, t + 1, sum + s * w)
    }

conv_frame : List(I32), List(I32), U64, U64, U64, I32 -> I32
conv_frame = |sig, kerns, kbase, pos, out_len, acc|
    if pos >= out_len {
        acc
    } else {
        y = fir_tap(sig, kerns, pos, kbase, 0, 0) // 16
        conv_frame(sig, kerns, kbase, pos + 1, out_len, mod_p(acc * 29 + y))
    }

conv_bank : List(I32), List(I32), U64, I32 -> I32
conv_bank = |sig, kerns, k, acc|
    if k >= 8 {
        acc
    } else {
        conv_bank(sig, kerns, k + 1, conv_frame(sig, kerns, k * 16, 0, 241, acc))
    }

run_frames : List(I32), I32, I32 -> I32
run_frames = |kerns, f, acc|
    if f >= 4 {
        acc
    } else {
        sig = build_signal(0, 256, f + 1, [])
        run_frames(kerns, f + 1, conv_bank(sig, kerns, 0, acc))
    }

main! : () => I32
main! = || {
    kerns = build_kernels(0, 128, [])
    run_frames(kerns, 0, 0)
}

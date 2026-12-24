app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i32 : List(I32), U64, I32 -> List(I32)
set_i32 = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(ys) => ys
        Err(_) => xs
    }

make_zeros : U64, U64, List(I32) -> List(I32)
make_zeros = |i, n, acc|
    if i >= n { acc } else { make_zeros(i + 1, n, List.append(acc, 0)) }

build_luma : U64, U64, List(I32) -> List(I32)
build_luma = |i, n, acc|
    if i >= n {
        acc
    } else {
        a = ((i * 53 + 17) % 128).to_i32_wrap()
        b = ((i * 19 + 7) % 64).to_i32_wrap()
        v = 32 + (a + b) // 2
        build_luma(i + 1, n, List.append(acc, v))
    }

accum_hist : List(I32), U64, List(I32) -> List(I32)
accum_hist = |img, i, hist|
    if i >= List.len(img) {
        hist
    } else {
        bin = get_i32(img, i).to_u64_wrap()
        c = get_i32(hist, bin)
        accum_hist(img, i + 1, set_i32(hist, bin, c + 1))
    }

build_cdf : List(I32), U64, I32, I32, List(I32) -> (List(I32), I32)
build_cdf = |hist, i, run, cdf_min, out|
    if i >= 256 {
        (out, cdf_min)
    } else {
        nrun = run + get_i32(hist, i)
        nmin = if cdf_min == 0 and nrun > 0 { nrun } else { cdf_min }
        build_cdf(hist, i + 1, nrun, nmin, List.append(out, nrun))
    }

build_lut : List(I32), U64, I32, I32, List(I32) -> List(I32)
build_lut = |cdf, i, cdf_min, denom, out|
    if i >= 256 {
        out
    } else {
        c = get_i32(cdf, i)
        mapped = if c <= cdf_min or denom <= 0 {
            0
        } else {
            (((c - cdf_min).to_i64() * 255) // denom.to_i64()).to_i32_wrap()
        }
        build_lut(cdf, i + 1, cdf_min, denom, List.append(out, mapped))
    }

apply_lut : List(I32), List(I32), U64, I32 -> I32
apply_lut = |img, lut, i, acc|
    if i >= List.len(img) {
        acc
    } else {
        p = get_i32(lut, get_i32(img, i).to_u64_wrap())
        apply_lut(img, lut, i + 1, mod_p(acc * 29 + p))
    }

main! : () => I32
main! = || {
    img = build_luma(0, 4096, [])
    hist = accum_hist(img, 0, make_zeros(0, 256, []))
    (cdf, cdf_min) = build_cdf(hist, 0, 0, 0, [])
    lut = build_lut(cdf, 0, cdf_min, 4096 - cdf_min, [])
    apply_lut(img, lut, 0, 0)
}

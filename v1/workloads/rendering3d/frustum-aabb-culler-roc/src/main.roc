app [main!] { pf: platform "./platform/main.roc" }

mod_p : I32 -> I32
mod_p = |x| ((x % 16777213) + 16777213) % 16777213

get_i32 : List(I32), U64 -> I32
get_i32 = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

# 6 frustum planes: (nx, ny, nz, d) stride 4, inward-pointing normals
build_planes : () -> List(I32)
build_planes = || [
    1024, 0, 512, 4096,
    -1024, 0, 512, 4096,
    0, 1024, 512, 4096,
    0, -1024, 512, 4096,
    0, 0, 1024, -512,
    0, 0, -1024, 24000,
]

plane_outside : List(I32), U64, I32, I32, I32, I32, I32, I32 -> Bool
plane_outside = |pl, p, minx, miny, minz, maxx, maxy, maxz|
    if p >= 6 {
        False
    } else {
        b = p * 4
        nx = get_i32(pl, b)
        ny = get_i32(pl, b + 1)
        nz = get_i32(pl, b + 2)
        d = get_i32(pl, b + 3)
        px = if nx >= 0 { maxx } else { minx }
        py = if ny >= 0 { maxy } else { miny }
        pz = if nz >= 0 { maxz } else { minz }
        dist = nx.to_i64() * px.to_i64() + ny.to_i64() * py.to_i64() + nz.to_i64() * pz.to_i64() + d.to_i64() * 1024
        if dist < 0 {
            True
        } else {
            plane_outside(pl, p + 1, minx, miny, minz, maxx, maxy, maxz)
        }
    }

cull_boxes : List(I32), U64, I32, I32 -> I32
cull_boxes = |pl, i, vis, acc|
    if i >= 1024 {
        mod_p(acc * 37 + vis)
    } else {
        ii = i.to_i32_wrap()
        cx = ((ii * 197 + 31) % 32000) - 16000
        cy = ((ii * 263 + 73) % 32000) - 16000
        cz = ((ii * 311 + 19) % 30000) - 2000
        ext = 120 + (ii % 8) * 60
        out = plane_outside(pl, 0, cx - ext, cy - ext, cz - ext, cx + ext, cy + ext, cz + ext)
        if out {
            cull_boxes(pl, i + 1, vis, acc)
        } else {
            cull_boxes(pl, i + 1, vis + 1, mod_p(acc * 29 + ii + 1))
        }
    }

main! : () => I32
main! = || cull_boxes(build_planes(), 0, 0, 0)

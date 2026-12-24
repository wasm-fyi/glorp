app [main!] { pf: platform "./platform/main.roc" }

get_i : List(I32), U64 -> I32
get_i = |xs, i|
    match List.get(xs, i) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, i, v|
    match List.set(xs, i, v) {
        Ok(l) => l
        Err(_) => xs
    }

# 32 fixed tumbling windows of width 60s, packed into 4*32 = 128 ints:
# [0..32)=count, [32..64)=sum, [64..96)=min, [96..128)=max
init_windows : U64, List(I32) -> List(I32)
init_windows = |i, xs|
    if i >= 128 {
        xs
    } else if i >= 64 and i < 96 {
        init_windows(i + 1, List.append(xs, 1000000))
    } else if i >= 96 {
        init_windows(i + 1, List.append(xs, -1000000))
    } else {
        init_windows(i + 1, List.append(xs, 0))
    }

# Ingest out-of-order events with timestamp jitter into tumbling windows
ingest : I32, I32, List(I32) -> List(I32)
ingest = |i, seed, win|
    if i >= 500 {
        win
    } else {
        ns = (seed * 173 + 67) % 4093
        # Event time advances roughly with i, plus out-of-order jitter in [-90, +90]
        base_ts = i * 3 + 100
        jitter = (ns % 181) - 90
        ts = base_ts + jitter
        wid = I32.to_u64_wrap((ts // 60) % 32)
        val = (ns % 400) - 50
        cnt = get_i(win, wid) + 1
        sm = get_i(win, 32 + wid) + val
        cur_min = get_i(win, 64 + wid)
        cur_max = get_i(win, 96 + wid)
        nmin = if val < cur_min { val } else { cur_min }
        nmax = if val > cur_max { val } else { cur_max }
        w1 = set_i(set_i(win, wid, cnt), 32 + wid, sm)
        w2 = set_i(set_i(w1, 64 + wid, nmin), 96 + wid, nmax)
        ingest(i + 1, ns, w2)
    }

fold_windows : U64, List(I32), I32 -> I32
fold_windows = |w, win, acc|
    if w >= 32 {
        acc
    } else {
        cnt = get_i(win, w)
        if cnt == 0 {
            fold_windows(w + 1, win, acc)
        } else {
            sm = get_i(win, 32 + w)
            mn = get_i(win, 64 + w)
            mx = get_i(win, 96 + w)
            term = (cnt * 17 + sm + mn + mx + 100000) % 16777213
            fold_windows(w + 1, win, (acc * 31 + term) % 16777213)
        }
    }

main! = || {
    win = ingest(0, 41, init_windows(0, []))
    fold_windows(0, win, 19) % 16777213
}

app [main!] { pf: platform "./platform/main.roc" }

mod_val : I32
mod_val = 16777213

norm_mod : I32 -> I32
norm_mod = |x| ((x % mod_val) + mod_val) % mod_val

get_i : List(I32), U64 -> I32
get_i = |xs, idx|
    match List.get(xs, idx) {
        Ok(v) => v
        Err(_) => 0
    }

set_i : List(I32), U64, I32 -> List(I32)
set_i = |xs, idx, val|
    match List.set(xs, idx, val) {
        Ok(ys) => ys
        Err(_) => xs
    }

# Generate n jobs stored in parallel lists: starts, finishes, weights
gen_jobs : I32, I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
gen_jobs = |i, n, seed, ss, fs, ws|
    if i >= n {
        (ss, fs, ws)
    } else {
        st = ((seed * 37 + i * 193 + i * i * 7) % 400 + 400) % 400
        dur = ((seed * 19 + i * 53) % 45 + 45) % 45 + 8
        wt = ((seed * 29 + i * 83) % 150 + 150) % 150 + 10
        gen_jobs(i + 1, n, seed, List.append(ss, st), List.append(fs, st + dur), List.append(ws, wt))
    }

# Insertion sort jobs by finish time ascending
insert_shift : I32, I32, I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
insert_shift = |j, ks, kf, kw, ss, fs, ws|
    if j < 0 {
        (set_i(ss, 0, ks), set_i(fs, 0, kf), set_i(ws, 0, kw))
    } else {
        fj = get_i(fs, j.to_u64_wrap())
        if fj > kf {
            j1 = (j + 1).to_u64_wrap()
            ju = j.to_u64_wrap()
            insert_shift(
                j - 1,
                ks,
                kf,
                kw,
                set_i(ss, j1, get_i(ss, ju)),
                set_i(fs, j1, fj),
                set_i(ws, j1, get_i(ws, ju)),
            )
        } else {
            j1 = (j + 1).to_u64_wrap()
            (set_i(ss, j1, ks), set_i(fs, j1, kf), set_i(ws, j1, kw))
        }
    }

sort_jobs : I32, I32, List(I32), List(I32), List(I32) -> (List(I32), List(I32), List(I32))
sort_jobs = |i, n, ss, fs, ws|
    if i >= n {
        (ss, fs, ws)
    } else {
        iu = i.to_u64_wrap()
        (ss2, fs2, ws2) = insert_shift(i - 1, get_i(ss, iu), get_i(fs, iu), get_i(ws, iu), ss, fs, ws)
        sort_jobs(i + 1, n, ss2, fs2, ws2)
    }

# Binary search for latest job index < hi with finish <= target_start (returns -1 if none)
bsearch_prev : List(I32), I32, I32, I32, I32 -> I32
bsearch_prev = |fs, lo, hi, target, ans|
    if lo > hi {
        ans
    } else {
        mid = (lo + hi) // 2
        if get_i(fs, mid.to_u64_wrap()) <= target {
            bsearch_prev(fs, mid + 1, hi, target, mid)
        } else {
            bsearch_prev(fs, lo, mid - 1, target, ans)
        }
    }

# Weighted interval scheduling DP: dp[i+1] = max(dp[i], w[i] + dp[prev(i)+1])
run_dp : I32, I32, List(I32), List(I32), List(I32), List(I32) -> List(I32)
run_dp = |i, n, ss, fs, ws, dp|
    if i >= n {
        dp
    } else {
        iu = i.to_u64_wrap()
        p = bsearch_prev(fs, 0, i - 1, get_i(ss, iu), -1)
        incl = get_i(ws, iu) + get_i(dp, (p + 1).to_u64_wrap())
        excl = get_i(dp, iu)
        best = if incl > excl { incl } else { excl }
        run_dp(i + 1, n, ss, fs, ws, List.append(dp, best))
    }

run_instances : I32, I32 -> I32
run_instances = |inst, acc|
    if inst >= 16 {
        acc
    } else {
        n = 64
        (ss0, fs0, ws0) = gen_jobs(0, n, 41 + inst * 23, [], [], [])
        (ss, fs, ws) = sort_jobs(1, n, ss0, fs0, ws0)
        dp = run_dp(0, n, ss, fs, ws, [0])
        opt = get_i(dp, n.to_u64_wrap())
        mid_dp = get_i(dp, (n // 2).to_u64_wrap())
        run_instances(inst + 1, norm_mod(acc * 31 + opt * 7 + mid_dp))
    }

main! = || run_instances(0, 101)

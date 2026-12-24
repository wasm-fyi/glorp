def sort_by_finish(st: list[int], fn: list[int], wt: list[int], n: int) -> None:
    # Insertion sort by finish time (fast for n=96)
    i: int = 1
    while i < n:
        ks: int = st[i]
        kf: int = fn[i]
        kw: int = wt[i]
        j: int = i - 1
        while j >= 0 and fn[j] > kf:
            st[j + 1] = st[j]
            fn[j + 1] = fn[j]
            wt[j + 1] = wt[j]
            j = j - 1
        st[j + 1] = ks
        fn[j + 1] = kf
        wt[j + 1] = kw
        i = i + 1


def find_prev_compat(fn: list[int], i: int, target_start: int) -> int:
    lo: int = 0
    hi: int = i - 1
    ans: int = -1
    while lo <= hi:
        mid: int = (lo + hi) >> 1
        if fn[mid] <= target_start:
            ans = mid
            lo = mid + 1
        else:
            hi = mid - 1
    return ans


ST: list[int] = [0] * 96
FN: list[int] = [0] * 96
WT: list[int] = [0] * 96
DP: list[int] = [0] * 97


def benchmark() -> int:
    n: int = 96
    st: list[int] = ST
    fn: list[int] = FN
    wt: list[int] = WT
    dp: list[int] = DP

    seed: int = 22307
    checksum: int = 0
    trial: int = 0
    while trial < 48:
        i: int = 0
        while i < n:
            seed = (seed * 1499 + 27449) & 0x7FFF
            s: int = seed % 500
            seed = (seed * 1499 + 27449) & 0x7FFF
            dur: int = 5 + (seed % 60)
            seed = (seed * 1499 + 27449) & 0x7FFF
            w: int = 10 + (seed % 150)
            st[i] = s
            fn[i] = s + dur
            wt[i] = w
            i = i + 1

        sort_by_finish(st, fn, wt, n)
        dp[0] = 0
        i = 0
        while i < n:
            p: int = find_prev_compat(fn, i, st[i])
            take: int = wt[i] + dp[p + 1]
            skip: int = dp[i]
            dp[i + 1] = take if take > skip else skip
            i = i + 1

        checksum = (checksum * 31 + dp[n]) % 16777213
        trial = trial + 1

    return checksum

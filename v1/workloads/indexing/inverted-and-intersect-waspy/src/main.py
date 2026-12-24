def gallop_lower_bound(arr: list[int], lo: int, hi: int, target: int) -> int:
    if lo >= hi or arr[lo] >= target:
        return lo
    step: int = 1
    prev: int = lo
    curr: int = lo + step
    while curr < hi and arr[curr] < target:
        prev = curr
        step = step << 1
        curr = lo + step
    if curr > hi:
        curr = hi
    left: int = prev
    right: int = curr
    while left < right:
        mid: int = (left + right) // 2
        if arr[mid] < target:
            left = mid + 1
        else:
            right = mid
    return left

def intersect_two(a: list[int], na: int, b: list[int], nb: int) -> int:
    ia: int = 0
    ib: int = 0
    acc: int = 0
    matches: int = 0
    while ia < na and ib < nb:
        va: int = a[ia]
        vb: int = b[ib]
        if va == vb:
            matches += 1
            acc = (acc * 13 + va) % 16777213
            ia += 1
            ib += 1
        elif va < vb:
            ia = gallop_lower_bound(a, ia + 1, na, vb)
        else:
            ib = gallop_lower_bound(b, ib + 1, nb, va)
    return (acc + matches * 97) % 16777213

LA: list[int] = [0] * 192
LB: list[int] = [0] * 160
LC: list[int] = [0] * 192

def benchmark() -> int:
    na: int = 192
    nb: int = 160
    nc: int = 192
    la: list[int] = LA
    lb: list[int] = LB
    lc: list[int] = LC
    seed: int = 777
    total: int = 0
    rnd: int = 0
    while rnd < 4:
        v: int = 0
        i: int = 0
        while i < na:
            seed = (seed * 25173 + 13849) & 0xFFFF
            v += 1 + (seed & 7)
            la[i] = v
            i += 1
        v = 0
        i = 0
        while i < nb:
            seed = (seed * 25173 + 13849) & 0xFFFF
            v += 1 + (seed & 15)
            lb[i] = v
            i += 1
        v = 0
        i = 0
        while i < nc:
            seed = (seed * 25173 + 13849) & 0xFFFF
            v += 1 + (seed & 11)
            lc[i] = v
            i += 1
        r1: int = intersect_two(la, na, lb, nb)
        r2: int = intersect_two(lb, nb, lc, nc)
        r3: int = intersect_two(la, na, lc, nc)
        total = (total * 17 + r1 + r2 * 3 + r3 * 7) % 16777213
        rnd += 1
    return total

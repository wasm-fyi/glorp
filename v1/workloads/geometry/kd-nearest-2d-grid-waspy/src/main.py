def sort_slice(px: list[int], py: list[int], lo: int, hi: int, axis: int) -> int:
    # Insertion sort subarray [lo, hi] by x (axis=0) or y (axis=1)
    i: int = lo + 1
    while i <= hi:
        kx: int = px[i]
        ky: int = py[i]
        kv: int = kx if axis == 0 else ky
        j: int = i - 1
        while j >= lo:
            jv: int = px[j] if axis == 0 else py[j]
            if jv <= kv:
                break
            px[j + 1] = px[j]
            py[j + 1] = py[j]
            j = j - 1
        px[j + 1] = kx
        py[j + 1] = ky
        i = i + 1
    return 0


ST_LO: list[int] = [0] * 32
ST_HI: list[int] = [0] * 32
ST_AX: list[int] = [0] * 32
PX: list[int] = [0] * 96
PY: list[int] = [0] * 96
Q_LO: list[int] = [0] * 32
Q_HI: list[int] = [0] * 32
Q_AX: list[int] = [0] * 32


def build_kd(px: list[int], py: list[int], n: int) -> int:
    st_lo: list[int] = ST_LO
    st_hi: list[int] = ST_HI
    st_ax: list[int] = ST_AX
    top: int = 0
    st_lo[0] = 0
    st_hi[0] = n - 1
    st_ax[0] = 0
    top = 1
    while top > 0:
        top = top - 1
        lo: int = st_lo[top]
        hi: int = st_hi[top]
        ax: int = st_ax[top]
        if lo < hi:
            sort_slice(px, py, lo, hi, ax)
            mid: int = (lo + hi) >> 1
            nax: int = 1 - ax
            if mid + 1 <= hi:
                st_lo[top] = mid + 1
                st_hi[top] = hi
                st_ax[top] = nax
                top = top + 1
            if lo <= mid - 1:
                st_lo[top] = lo
                st_hi[top] = mid - 1
                st_ax[top] = nax
                top = top + 1
    return 0


def benchmark() -> int:
    n: int = 96
    px: list[int] = PX
    py: list[int] = PY
    q_lo: list[int] = Q_LO
    q_hi: list[int] = Q_HI
    q_ax: list[int] = Q_AX

    rng: int = 717171
    i: int = 0
    while i < n:
        rng = (rng * 1597 + 51749) & 1048575
        px[i] = (rng >> 2) % 2000
        py[i] = (rng >> 8) % 2000
        i = i + 1

    build_kd(px, py, n)

    # Answer 240 nearest-neighbor queries with branch-and-bound pruning
    checksum: int = 0
    visited_total: int = 0
    q: int = 0
    while q < 240:
        rng = (rng * 1597 + 51749) & 1048575
        qx: int = (rng >> 2) % 2000
        qy: int = (rng >> 8) % 2000

        best_d2: int = 2000000000
        best_idx: int = 0
        top: int = 0
        q_lo[0] = 0
        q_hi[0] = n - 1
        q_ax[0] = 0
        top = 1

        while top > 0:
            top = top - 1
            lo: int = q_lo[top]
            hi: int = q_hi[top]
            ax: int = q_ax[top]
            if lo > hi:
                continue
            mid: int = (lo + hi) >> 1
            visited_total = visited_total + 1
            dx: int = qx - px[mid]
            dy: int = qy - py[mid]
            d2: int = dx * dx + dy * dy
            if d2 < best_d2:
                best_d2 = d2
                best_idx = mid

            diff: int = dx if ax == 0 else dy
            nax: int = 1 - ax
            # Push far side first (if within best_d2), then near side on top
            if diff <= 0:
                if diff * diff < best_d2 and mid + 1 <= hi:
                    q_lo[top] = mid + 1
                    q_hi[top] = hi
                    q_ax[top] = nax
                    top = top + 1
                if lo <= mid - 1:
                    q_lo[top] = lo
                    q_hi[top] = mid - 1
                    q_ax[top] = nax
                    top = top + 1
            else:
                if diff * diff < best_d2 and lo <= mid - 1:
                    q_lo[top] = lo
                    q_hi[top] = mid - 1
                    q_ax[top] = nax
                    top = top + 1
                if mid + 1 <= hi:
                    q_lo[top] = mid + 1
                    q_hi[top] = hi
                    q_ax[top] = nax
                    top = top + 1

        checksum = (checksum * 31 + best_idx + (best_d2 & 65535)) % 16777213
        q = q + 1

    return (checksum + visited_total * 7) % 16777213

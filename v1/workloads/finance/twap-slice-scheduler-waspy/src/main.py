def benchmark() -> int:
    num_buckets: int = 32
    vol_prof: list[int] = [0] * 32
    mkt_px: list[int] = [0] * 32
    bucket_exec: list[int] = [0] * 32

    # U-shaped intraday volume profile and synthetic mid-price path (in cents)
    total_prof: int = 0
    b: int = 0
    while b < num_buckets:
        dist: int = b - 16
        if dist < 0:
            dist = -dist
        w: int = 10 + ((dist * dist) >> 2)
        vol_prof[b] = w
        total_prof = total_prof + w
        mkt_px[b] = 10000 + ((b * 37 + (b & 3) * 19) % 240) - 120
        b = b + 1

    total_cost: int = 0
    total_fees: int = 0
    total_slip: int = 0
    order: int = 0
    while order < 24:
        parent_qty: int = 5000 + order * 350
        arrival_px: int = mkt_px[order & 7]
        remaining: int = parent_qty
        cum_prof: int = 0
        b = 0
        while b < num_buckets:
            cum_prof = cum_prof + vol_prof[b]
            target_cum: int = (parent_qty * cum_prof) // total_prof
            done: int = parent_qty - remaining
            slice_qty: int = target_cum - done
            if slice_qty > remaining:
                slice_qty = remaining
            if slice_qty > 0:
                # Temporary market impact proportional to slice participation
                impact: int = (slice_qty * 3) // (vol_prof[b] * 4 + 1)
                exec_px: int = mkt_px[b] + impact + ((order + b) & 3)
                notional: int = slice_qty * exec_px
                # Fee: 2 bps -> notional // 5000
                fee: int = notional // 5000
                slip: int = (exec_px - arrival_px) * slice_qty
                if slip < 0:
                    slip = -slip
                total_cost = (total_cost + (notional % 16777213)) % 16777213
                total_fees = (total_fees + fee) % 16777213
                total_slip = (total_slip + (slip % 16777213)) % 16777213
                bucket_exec[b] = bucket_exec[b] + slice_qty
                remaining = remaining - slice_qty
            b = b + 1
        order = order + 1

    checksum: int = (total_cost + total_fees * 19 + total_slip * 7) % 16777213
    b = 0
    while b < num_buckets:
        checksum = (checksum * 13 + (bucket_exec[b] & 65535)) % 16777213
        b = b + 1
    return checksum

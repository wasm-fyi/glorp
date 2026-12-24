def benchmark() -> int:
    # Fixed-point scale = 10000 (basis points)
    num_bonds: int = 40
    pv_table: list[int] = [0] * 40
    scale: int = 10000

    total_pv: int = 0
    total_accrued: int = 0
    b: int = 0
    while b < num_bonds:
        face: int = 100000 + (b & 7) * 25000
        coupon_bps: int = 250 + (b % 9) * 35  # semi-annual coupon in bps
        yield_bps: int = 200 + ((b * 3) % 11) * 40
        periods: int = 12 + (b % 16)
        coupon_cf: int = (face * coupon_bps) // scale

        # Compute discount factor iteratively: df_t = df_{t-1} * scale // (scale + yield_bps)
        df: int = scale
        bond_pv: int = 0
        carrying: int = (face * 96) // 100
        p: int = 1
        while p <= periods:
            df = (df * scale) // (scale + yield_bps)
            cf: int = coupon_cf
            if p == periods:
                cf = cf + face
            pv_cf: int = (cf * df) // scale
            bond_pv = bond_pv + pv_cf

            # Effective interest amortization
            eff_int: int = (carrying * yield_bps) // scale
            amort: int = eff_int - coupon_cf
            carrying = carrying + amort
            # Mid-period accrual day-count (actual/180)
            days: int = 30 + ((b + p) % 150)
            accrued: int = (coupon_cf * days) // 180
            total_accrued = (total_accrued + accrued) % 16777213
            p = p + 1

        pv_table[b] = bond_pv
        total_pv = (total_pv + (bond_pv % 16777213)) % 16777213
        b = b + 1

    checksum: int = (total_pv + total_accrued * 13) % 16777213
    b = 0
    while b < num_bonds:
        checksum = (checksum * 17 + (pv_table[b] % 65535)) % 16777213
        b = b + 1
    return checksum

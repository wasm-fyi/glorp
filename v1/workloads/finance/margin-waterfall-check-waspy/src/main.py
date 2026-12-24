def benchmark() -> int:
    num_portfolios: int = 32
    num_assets: int = 8
    qty: list[int] = [0] * 256
    base_px: list[int] = [0] * 8
    haircut_pct: list[int] = [0] * 8
    shock_pct: list[int] = [0] * 8

    a: int = 0
    while a < num_assets:
        base_px[a] = 50 + a * 35
        haircut_pct[a] = 5 + a * 4  # 5%..33% collateral haircut
        shock_pct[a] = 8 + ((a * 7) % 22)  # stress drop percentage
        a = a + 1

    rng: int = 771123
    p: int = 0
    while p < num_portfolios:
        a = 0
        while a < num_assets:
            rng = (rng * 1597 + 51749) & 1048575
            # Signed position: positive = long collateral, negative = short exposure
            pos: int = ((rng >> 10) & 127) - 32
            qty[p * num_assets + a] = pos
            a = a + 1
        p = p + 1

    margin_calls: int = 0
    total_shortfall: int = 0
    checksum: int = 0

    scenario: int = 0
    while scenario < 6:
        p = 0
        while p < num_portfolios:
            net_collateral: int = 0
            gross_req: int = 0
            a = 0
            while a < num_assets:
                q: int = qty[p * num_assets + a]
                sh: int = shock_pct[a] + scenario * 3
                stressed_px: int = (base_px[a] * (100 - sh)) // 100
                if stressed_px < 1:
                    stressed_px = 1
                if q > 0:
                    val: int = q * stressed_px
                    eligible: int = (val * (100 - haircut_pct[a])) // 100
                    net_collateral = net_collateral + eligible
                    gross_req = gross_req + (val * 15) // 100
                else:
                    abs_q: int = -q
                    liab: int = abs_q * (base_px[a] * (100 + sh)) // 100
                    gross_req = gross_req + (liab * 30) // 100
                a = a + 1

            # Waterfall: initial margin requirement minus haircutted collateral
            if net_collateral < gross_req:
                shortfall: int = gross_req - net_collateral
                margin_calls = margin_calls + 1
                total_shortfall = (total_shortfall + shortfall) % 16777213
                checksum = (checksum * 31 + (shortfall & 65535)) % 16777213
            else:
                excess: int = net_collateral - gross_req
                checksum = (checksum + (excess & 4095)) % 16777213
            p = p + 1
        scenario = scenario + 1

    return (checksum + margin_calls * 409 + total_shortfall) % 16777213

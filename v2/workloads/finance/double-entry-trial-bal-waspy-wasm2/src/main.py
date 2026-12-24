def benchmark() -> int:
    num_accts: int = 64
    debits: list[int] = [0] * 64
    credits: list[int] = [0] * 64

    rng: int = 424243
    batch: int = 0
    while batch < 800:
        rng = (rng * 1597 + 51749) & 1048575
        # 3-leg journal entry: 2 debit legs, 1 balancing credit leg (or vice versa)
        a1: int = (rng >> 14) & 63
        a2: int = (rng >> 8) & 63
        a3: int = (rng >> 2) & 63
        if a3 == a1:
            a3 = (a3 + 7) & 63
        amt1: int = 10 + (rng & 511)
        amt2: int = 10 + ((rng >> 9) & 255)
        total_amt: int = amt1 + amt2

        if (batch & 1) == 0:
            debits[a1] = debits[a1] + amt1
            debits[a2] = debits[a2] + amt2
            credits[a3] = credits[a3] + total_amt
        else:
            credits[a1] = credits[a1] + amt1
            credits[a2] = credits[a2] + amt2
            debits[a3] = debits[a3] + total_amt
        batch = batch + 1

    # Verify zero-sum trial balance across all accounts
    sum_dr: int = 0
    sum_cr: int = 0
    net_abs: int = 0
    checksum: int = 0
    a: int = 0
    while a < num_accts:
        dr: int = debits[a]
        cr: int = credits[a]
        sum_dr = sum_dr + dr
        sum_cr = sum_cr + cr
        net: int = dr - cr
        if net < 0:
            net = -net
        net_abs = (net_abs + net) % 16777213
        checksum = (checksum * 31 + ((dr ^ cr) & 65535)) % 16777213
        a = a + 1

    balanced_flag: int = 1 if sum_dr == sum_cr else 0
    return (checksum + net_abs + balanced_flag * 997 + (sum_dr % 16777213)) % 16777213

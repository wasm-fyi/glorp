module main;

import u128;
import amm;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn ulong benchmark() @export("benchmark") {
    Router router;
    amm::router_init(&router);

    uint p0 = amm::create_pool(&router, 0, 1);
    uint p1 = amm::create_pool(&router, 1, 2);
    uint p2 = amm::create_pool(&router, 2, 3);
    uint p3 = amm::create_pool(&router, 0, 3);

    ulong h = 14695981039346656037;

    Uint128 a0, a1, lp0, lp1, lp2, lp3;
    u128::set_u64(&a0, 500000000000); u128::set_u64(&a1, 1000000000000);
    amm::add_liquidity(&router.pools[p0], &a0, &a1, &lp0);
    u128::set_u64(&a0, 800000000000); u128::set_u64(&a1, 400000000000);
    amm::add_liquidity(&router.pools[p1], &a0, &a1, &lp1);
    u128::set_u64(&a0, 600000000000); u128::set_u64(&a1, 1200000000000);
    amm::add_liquidity(&router.pools[p2], &a0, &a1, &lp2);
    u128::set_u64(&a0, 700000000000); u128::set_u64(&a1, 700000000000);
    amm::add_liquidity(&router.pools[p3], &a0, &a1, &lp3);
    h = fnv1a64_u64(h, lp0.lo ^ lp1.lo ^ lp2.lo ^ lp3.lo);

    ulong rng = 0x13579BDF2468ACE0;
    for (uint step = 0; step < 120; step++) {
        ulong r = splitmix64(&rng);
        ulong amt_in = 10000000 + (r % 5000000000);
        Uint128 in_u, out_u;
        u128::set_u64(&in_u, amt_in);

        if ((step % 3) == 0) {
            uint[3] pids = { p0, p1, p2 };
            bool[3] dirs = { true, true, true };
            amm::swap_exact_multi_hop(&router, &pids[0], &dirs[0], 3, &in_u, &out_u);
            h = fnv1a64_u64(h, out_u.lo);
        } else if ((step % 3) == 1) {
            uint[2] pids = { p3, p0 };
            bool[2] dirs = { false, true };
            amm::swap_exact_multi_hop(&router, &pids[0], &dirs[0], 2, &in_u, &out_u);
            h = fnv1a64_u64(h, out_u.lo);
        } else {
            Uint128 arb0, arb2;
            amm::arbitrage_to_price(&router.pools[p0], 2, 1, &arb0);
            amm::arbitrage_to_price(&router.pools[p2], 2, 1, &arb2);
            h = fnv1a64_u64(h, arb0.lo ^ arb2.lo);
        }

        if ((step % 20) == 10) {
            Uint128 m, half, r0, r1;
            u128::set_u64(&a0, 20000000000); u128::set_u64(&a1, 10000000000);
            amm::add_liquidity(&router.pools[p1], &a0, &a1, &m);
            u128::shr1(&half, &m);
            amm::remove_liquidity(&router.pools[p1], &half, &r0, &r1);
            h = fnv1a64_u64(h, r0.lo + r1.lo);
        }
    }

    for (uint i = 0; i < router.pool_count; i++) {
        h = fnv1a64_u64(h, router.pools[i].reserve0.lo);
        h = fnv1a64_u64(h, router.pools[i].reserve1.lo);
        h = fnv1a64_u64(h, router.pools[i].fee0_acc);
        h = fnv1a64_u64(h, router.pools[i].fee1_acc);
    }
    return h;
}

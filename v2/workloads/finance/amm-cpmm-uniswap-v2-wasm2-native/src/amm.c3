module amm;

import u128;

const uint MAX_POOLS = 8;
const ulong MINIMUM_LIQUIDITY = 1000;

struct Pool {
    uint token0;
    uint token1;
    Uint128 reserve0;
    Uint128 reserve1;
    Uint128 total_supply;
    ulong fee0_acc;
    ulong fee1_acc;
    uint swap_count;
}

struct Router {
    Pool[MAX_POOLS] pools;
    uint pool_count;
}

fn void router_init(Router* r) {
    r.pool_count = 0;
}

fn uint create_pool(Router* r, uint t0, uint t1) {
    uint id = r.pool_count++;
    r.pools[id].token0 = t0;
    r.pools[id].token1 = t1;
    u128::set_u64(&r.pools[id].reserve0, 0);
    u128::set_u64(&r.pools[id].reserve1, 0);
    u128::set_u64(&r.pools[id].total_supply, 0);
    r.pools[id].fee0_acc = 0;
    r.pools[id].fee1_acc = 0;
    r.pools[id].swap_count = 0;
    return id;
}

fn void add_liquidity(Pool* p, Uint128* amt0, Uint128* amt1, Uint128* minted_out) {
    if (u128::is_zero(&p.total_supply)) {
        Uint128 prod, prod_sqrt;
        u128::mul64(&prod, amt0.lo, amt1.lo);
        u128::sqrt_u128(&prod_sqrt, &prod);
        Uint128 min_liq = { MINIMUM_LIQUIDITY, 0 };
        if (u128::cmp(&prod_sqrt, &min_liq) > 0) {
            u128::sub(minted_out, &prod_sqrt, &min_liq);
        } else {
            u128::set_u64(minted_out, 0);
        }
        u128::add(&p.total_supply, minted_out, &min_liq);
        p.reserve0 = *amt0;
        p.reserve1 = *amt1;
    } else {
        Uint128 lp0, lp1;
        u128::mul_div(&lp0, amt0, &p.total_supply, &p.reserve0);
        u128::mul_div(&lp1, amt1, &p.total_supply, &p.reserve1);
        *minted_out = u128::cmp(&lp0, &lp1) <= 0 ? lp0 : lp1;
        u128::add(&p.total_supply, &p.total_supply, minted_out);
        u128::add(&p.reserve0, &p.reserve0, amt0);
        u128::add(&p.reserve1, &p.reserve1, amt1);
    }
}

fn void remove_liquidity(Pool* p, Uint128* liquidity, Uint128* out0, Uint128* out1) {
    u128::mul_div(out0, liquidity, &p.reserve0, &p.total_supply);
    u128::mul_div(out1, liquidity, &p.reserve1, &p.total_supply);
    u128::sub(&p.total_supply, &p.total_supply, liquidity);
    u128::sub(&p.reserve0, &p.reserve0, out0);
    u128::sub(&p.reserve1, &p.reserve1, out1);
}

/* Uniswap v2 exact-input formula with 0.3% (3/1000) fee */
fn void get_amount_out(Uint128* out, Uint128* amount_in, Uint128* reserve_in, Uint128* reserve_out) {
    if (u128::is_zero(amount_in) || u128::is_zero(reserve_in) || u128::is_zero(reserve_out)) {
        u128::set_u64(out, 0);
        return;
    }
    Uint128 amt_in_with_fee, r_scaled, denom;
    u128::mul_u64(&amt_in_with_fee, amount_in, 997);
    u128::mul_u64(&r_scaled, reserve_in, 1000);
    u128::add(&denom, &r_scaled, &amt_in_with_fee);
    u128::mul_div(out, &amt_in_with_fee, reserve_out, &denom);
}

fn void swap_pool(Pool* p, bool zero_for_one, Uint128* amount_in, Uint128* amount_out) {
    Uint128* r_in = zero_for_one ? &p.reserve0 : &p.reserve1;
    Uint128* r_out = zero_for_one ? &p.reserve1 : &p.reserve0;
    get_amount_out(amount_out, amount_in, r_in, r_out);
    if (u128::is_zero(amount_out)) return;

    Uint128 fee_num, fee, thousand;
    u128::set_u64(&thousand, 1000);
    u128::mul_u64(&fee_num, amount_in, 3);
    u128::div(&fee, &fee_num, &thousand);

    if (zero_for_one) {
        u128::add(&p.reserve0, &p.reserve0, amount_in);
        u128::sub(&p.reserve1, &p.reserve1, amount_out);
        p.fee0_acc += fee.lo;
    } else {
        u128::add(&p.reserve1, &p.reserve1, amount_in);
        u128::sub(&p.reserve0, &p.reserve0, amount_out);
        p.fee1_acc += fee.lo;
    }
    p.swap_count++;
}

fn void swap_exact_multi_hop(Router* r, uint* pool_ids, bool* dirs, uint hops, Uint128* amount_in, Uint128* amount_out) {
    Uint128 cur = *amount_in;
    Uint128 next;
    for (uint i = 0; i < hops; i++) {
        swap_pool(&r.pools[pool_ids[i]], dirs[i], &cur, &next);
        cur = next;
    }
    *amount_out = cur;
}

fn void arbitrage_to_price(Pool* p, ulong target_num, ulong target_den, Uint128* out) {
    Uint128 lhs, rhs;
    u128::mul_u64(&lhs, &p.reserve1, target_den);
    u128::mul_u64(&rhs, &p.reserve0, target_num);
    int c = u128::cmp(&lhs, &rhs);
    if (c == 0) {
        u128::set_u64(out, 0);
        return;
    }

    bool zero_for_one = (c > 0);
    Uint128* r_in = zero_for_one ? &p.reserve0 : &p.reserve1;
    Uint128* r_out = zero_for_one ? &p.reserve1 : &p.reserve0;
    ulong num = zero_for_one ? target_den : target_num;
    ulong den = zero_for_one ? target_num : target_den;

    Uint128 r_out_scaled, den_u, prod, sq, dx;
    u128::mul_u64(&r_out_scaled, r_out, num * 1000);
    u128::set_u64(&den_u, den * 997);
    u128::mul_div(&prod, r_in, &r_out_scaled, &den_u);
    u128::sqrt_u128(&sq, &prod);
    if (u128::cmp(&sq, r_in) <= 0) {
        u128::set_u64(out, 0);
        return;
    }
    u128::sub(&dx, &sq, r_in);
    swap_pool(p, zero_for_one, &dx, out);
}

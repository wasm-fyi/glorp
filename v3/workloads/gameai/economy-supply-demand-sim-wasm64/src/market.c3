module market;

const int NUM_TOWNS = 10;
const int NUM_GOODS = 8; // 0:Grain, 1:Timber, 2:Ore, 3:Coal, 4:Cloth, 5:Tools, 6:Spice, 7:Goldware
const int AGENTS_PER_TOWN = 24;
const int NUM_AGENTS = NUM_TOWNS * AGENTS_PER_TOWN;
const int NUM_CARAVANS = 40;
const int MAX_ORDERS = 64;

const float[NUM_GOODS] BASE_PRICES = { 8.0f, 10.0f, 14.0f, 12.0f, 16.0f, 28.0f, 40.0f, 65.0f };

struct Order
{
    int agent_id;
    float price;
    float qty;
}

struct OrderBook
{
    Order[MAX_ORDERS] bids;
    Order[MAX_ORDERS] asks;
    int num_bids;
    int num_asks;
    float clearing_price;
    float ema_price;
    float traded_vol;
    float unmet_demand;
    float unmet_supply;
}

struct Town
{
    OrderBook[NUM_GOODS] books;
    float[NUM_GOODS] prod_mult;
    float[NUM_GOODS] tax_rate;
}

struct Agent
{
    int town_id;
    int role; // 0:Farmer, 1:Logger, 2:Miner, 3:Smith, 4:Weaver, 5:Artisan
    float cash;
    float[NUM_GOODS] inv;
    float[NUM_GOODS] target;
    float[NUM_GOODS] belief_lo;
    float[NUM_GOODS] belief_hi;
    ulong rng;
}

struct Caravan
{
    int cur_town;
    int dst_town;
    int good_id;
    int travel_rem;
    float cargo_qty;
    float buy_cost;
    float cash;
    float total_profit;
}

struct EconomyState
{
    Town[NUM_TOWNS] towns;
    Agent[NUM_AGENTS] agents;
    Caravan[NUM_CARAVANS] caravans;
    float[NUM_TOWNS * NUM_TOWNS] road_dist;
    ulong total_trades;
    float total_volume_value;
}

fn float next_rand(ulong* rng) @inline
{
    *rng += 0x9E3779B97F4A7C15;
    ulong z = *rng;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    z ^= (z >> 31);
    return (float)(uint)(z >> 40) * (1.0f / 16777216.0f);
}

fn float clampf(float x, float lo, float hi) @inline
{
    if (x < lo) return lo;
    if (x > hi) return hi;
    return x;
}

fn void init_economy(EconomyState* eco)
{
    // Build weighted trade graph and compute Floyd-Warshall all-pairs shortest paths.
    for (int i = 0; i < NUM_TOWNS; i++)
    {
        for (int j = 0; j < NUM_TOWNS; j++)
        {
            eco.road_dist[i * NUM_TOWNS + j] = (i == j) ? 0.0f : 1e6f;
        }
    }

    // Ring + cross-chord trade routes with deterministic transport costs.
    for (int i = 0; i < NUM_TOWNS; i++)
    {
        int nxt = (i + 1) % NUM_TOWNS;
        float w1 = 1.2f + 0.3f * (float)(i % 3);
        eco.road_dist[i * NUM_TOWNS + nxt] = w1;
        eco.road_dist[nxt * NUM_TOWNS + i] = w1;

        int chord = (i + 3) % NUM_TOWNS;
        float w2 = 2.4f + 0.4f * (float)((i * 2) % 3);
        eco.road_dist[i * NUM_TOWNS + chord] = w2;
        eco.road_dist[chord * NUM_TOWNS + i] = w2;
    }

    for (int k = 0; k < NUM_TOWNS; k++)
    {
        for (int i = 0; i < NUM_TOWNS; i++)
        {
            float dik = eco.road_dist[i * NUM_TOWNS + k];
            for (int j = 0; j < NUM_TOWNS; j++)
            {
                float alt = dik + eco.road_dist[k * NUM_TOWNS + j];
                if (alt < eco.road_dist[i * NUM_TOWNS + j])
                {
                    eco.road_dist[i * NUM_TOWNS + j] = alt;
                }
            }
        }
    }

    // Initialize towns with distinct regional comparative advantages.
    for (int t = 0; t < NUM_TOWNS; t++)
    {
        for (int g = 0; g < NUM_GOODS; g++)
        {
            float bias = 0.75f;
            if ((t + g) % 5 == 0) { bias = 1.85f; }
            else if ((t + g) % 5 == 1) { bias = 1.35f; }
            else if ((t + g) % 5 == 4) { bias = 0.45f; }
            eco.towns[t].prod_mult[g] = bias;
            eco.towns[t].tax_rate[g] = 0.02f + 0.01f * (float)(t % 3);

            OrderBook* bk = &eco.towns[t].books[g];
            bk.num_bids = 0;
            bk.num_asks = 0;
            float init_p = BASE_PRICES[g] * (1.25f - 0.25f * bias);
            bk.clearing_price = init_p;
            bk.ema_price = init_p;
            bk.traded_vol = 0.0f;
            bk.unmet_demand = 0.0f;
            bk.unmet_supply = 0.0f;
        }
    }

    // Initialize NPC producers/consumers with belief ranges and initial stock.
    for (int a = 0; a < NUM_AGENTS; a++)
    {
        Agent* ag = &eco.agents[a];
        ag.town_id = a / AGENTS_PER_TOWN;
        ag.role = a % 6;
        ag.cash = 450.0f + 25.0f * (float)(a % 7);
        ag.rng = 0xCAFE000000000001 + (ulong)a * 0x9E3779B97F4A7C15;

        for (int g = 0; g < NUM_GOODS; g++)
        {
            float base_p = eco.towns[ag.town_id].books[g].ema_price;
            float jitter = 0.85f + 0.30f * next_rand(&ag.rng);
            ag.belief_lo[g] = base_p * jitter * 0.72f;
            ag.belief_hi[g] = base_p * jitter * 1.32f;
            ag.inv[g] = 3.0f + 2.0f * next_rand(&ag.rng);
            ag.target[g] = (g == 0 || g == 4) ? 5.0f : 3.0f;
            if (ag.role == 3 && (g == 2 || g == 3)) ag.target[g] = 6.0f; // Smith needs ore & coal
            if (ag.role == 5 && (g == 1 || g == 5)) ag.target[g] = 5.0f; // Artisan needs timber & tools
        }
    }

    // Initialize inter-town arbitrage caravans.
    for (int c = 0; c < NUM_CARAVANS; c++)
    {
        Caravan* cv = &eco.caravans[c];
        cv.cur_town = c % NUM_TOWNS;
        cv.dst_town = cv.cur_town;
        cv.good_id = -1;
        cv.travel_rem = 0;
        cv.cargo_qty = 0.0f;
        cv.buy_cost = 0.0f;
        cv.cash = 1200.0f;
        cv.total_profit = 0.0f;
    }

    eco.total_trades = 0;
    eco.total_volume_value = 0.0f;
}

fn void run_agent_production_simd(EconomyState* eco)
{
    for (int a = 0; a < NUM_AGENTS; a++)
    {
        Agent* ag = &eco.agents[a];
        int t = ag.town_id;
        Town* tw = &eco.towns[t];

        // Basic consumption across 8 goods using SIMD128 4-wide vectors.
        float[<4>] inv0 = { ag.inv[0], ag.inv[1], ag.inv[2], ag.inv[3] };
        float[<4>] inv1 = { ag.inv[4], ag.inv[5], ag.inv[6], ag.inv[7] };
        float[<4>] cons0 = { 0.38f, 0.12f, 0.04f, 0.06f };
        float[<4>] cons1 = { 0.18f, 0.08f, 0.05f, 0.02f };
        inv0 = inv0 - cons0;
        inv1 = inv1 - cons1;
        for (int k = 0; k < 4; k++)
        {
            ag.inv[k] = (inv0[k] > 0.0f) ? inv0[k] : 0.0f;
            ag.inv[k + 4] = (inv1[k] > 0.0f) ? inv1[k] : 0.0f;
        }

        // Role-specific production + input transformation.
        switch (ag.role)
        {
            case 0: // Farmer -> Grain & Cloth fiber
                ag.inv[0] += 1.65f * tw.prod_mult[0];
                ag.inv[6] += 0.25f * tw.prod_mult[6];
            case 1: // Logger -> Timber
                ag.inv[1] += 1.40f * tw.prod_mult[1];
            case 2: // Miner -> Ore & Coal
                ag.inv[2] += 1.15f * tw.prod_mult[2];
                ag.inv[3] += 1.10f * tw.prod_mult[3];
            case 3: // Smith: Ore + Coal -> Tools
                if (ag.inv[2] >= 0.8f && ag.inv[3] >= 0.8f)
                {
                    ag.inv[2] -= 0.8f;
                    ag.inv[3] -= 0.8f;
                    ag.inv[5] += 1.25f * tw.prod_mult[5];
                }
            case 4: // Weaver -> Cloth (boosted by Tools)
                {
                    float tool_bonus = (ag.inv[5] >= 0.2f) ? 1.35f : 0.90f;
                    if (ag.inv[5] >= 0.2f) ag.inv[5] -= 0.12f;
                    ag.inv[4] += 1.10f * tool_bonus * tw.prod_mult[4];
                }
            default: // Artisan: Timber + Tools -> Goldware / Luxury
                if (ag.inv[1] >= 0.5f && ag.inv[5] >= 0.3f)
                {
                    ag.inv[1] -= 0.5f;
                    ag.inv[5] -= 0.3f;
                    ag.inv[7] += 0.75f * tw.prod_mult[7];
                }
                else
                {
                    ag.inv[6] += 0.45f * tw.prod_mult[6];
                }
        }
    }
}

fn void submit_orders(EconomyState* eco)
{
    for (int t = 0; t < NUM_TOWNS; t++)
    {
        for (int g = 0; g < NUM_GOODS; g++)
        {
            eco.towns[t].books[g].num_bids = 0;
            eco.towns[t].books[g].num_asks = 0;
            eco.towns[t].books[g].traded_vol = 0.0f;
            eco.towns[t].books[g].unmet_demand = 0.0f;
            eco.towns[t].books[g].unmet_supply = 0.0f;
        }
    }

    for (int a = 0; a < NUM_AGENTS; a++)
    {
        Agent* ag = &eco.agents[a];
        Town* tw = &eco.towns[ag.town_id];

        for (int g = 0; g < NUM_GOODS; g++)
        {
            OrderBook* bk = &tw.books[g];
            float diff = ag.inv[g] - ag.target[g];
            float r = next_rand(&ag.rng);
            float mid = ag.belief_lo[g] + r * (ag.belief_hi[g] - ag.belief_lo[g]);
            mid = clampf(mid, 0.5f, 400.0f);

            if (diff < -0.25f && ag.cash > mid * 0.5f)
            {
                // Deficit -> post Bid
                float want = -diff;
                float max_afford = (ag.cash * 0.45f) / mid;
                float qty = (want < max_afford) ? want : max_afford;
                if (qty > 0.1f && bk.num_bids < MAX_ORDERS)
                {
                    bk.bids[bk.num_bids++] = { a, mid, qty };
                }
            }
            else if (diff > 0.35f)
            {
                // Surplus -> post Ask
                float qty = diff * 0.8f;
                if (qty > 0.1f && bk.num_asks < MAX_ORDERS)
                {
                    bk.asks[bk.num_asks++] = { a, mid, qty };
                }
            }
        }
    }
}

fn void clear_order_books(EconomyState* eco)
{
    for (int t = 0; t < NUM_TOWNS; t++)
    {
        for (int g = 0; g < NUM_GOODS; g++)
        {
            OrderBook* bk = &eco.towns[t].books[g];

            // Insertion sort bids descending by price.
            for (int i = 1; i < bk.num_bids; i++)
            {
                Order key = bk.bids[i];
                int j = i - 1;
                while (j >= 0 && bk.bids[j].price < key.price)
                {
                    bk.bids[j + 1] = bk.bids[j];
                    j--;
                }
                bk.bids[j + 1] = key;
            }

            // Insertion sort asks ascending by price.
            for (int i = 1; i < bk.num_asks; i++)
            {
                Order key = bk.asks[i];
                int j = i - 1;
                while (j >= 0 && bk.asks[j].price > key.price)
                {
                    bk.asks[j + 1] = bk.asks[j];
                    j--;
                }
                bk.asks[j + 1] = key;
            }

            int bi = 0;
            int ai = 0;
            float vol_sum = 0.0f;
            float val_sum = 0.0f;

            while (bi < bk.num_bids && ai < bk.num_asks)
            {
                Order* bid = &bk.bids[bi];
                Order* ask = &bk.asks[ai];
                if (bid.price < ask.price) break;

                float px = 0.5f * (bid.price + ask.price);
                float qty = (bid.qty < ask.qty) ? bid.qty : ask.qty;

                // Execute real transfer if buyer/seller are valid NPC agents (caravans encoded as -1 - cid).
                if (bid.agent_id >= 0 && ask.agent_id >= 0)
                {
                    Agent* buyer = &eco.agents[bid.agent_id];
                    Agent* seller = &eco.agents[ask.agent_id];
                    float max_buy = buyer.cash / px;
                    if (qty > max_buy) qty = max_buy;
                    if (qty > seller.inv[g]) qty = seller.inv[g];

                    if (qty > 0.01f)
                    {
                        float cost = qty * px;
                        buyer.cash -= cost;
                        seller.cash += cost;
                        buyer.inv[g] += qty;
                        seller.inv[g] -= qty;

                        // Narrow beliefs toward clearing price on success.
                        buyer.belief_lo[g] = clampf(buyer.belief_lo[g] * 0.85f + px * 0.12f, 0.5f, 350.0f);
                        buyer.belief_hi[g] = clampf(buyer.belief_hi[g] * 0.85f + px * 0.16f, buyer.belief_lo[g] + 0.5f, 400.0f);
                        seller.belief_lo[g] = clampf(seller.belief_lo[g] * 0.85f + px * 0.12f, 0.5f, 350.0f);
                        seller.belief_hi[g] = clampf(seller.belief_hi[g] * 0.85f + px * 0.16f, seller.belief_lo[g] + 0.5f, 400.0f);

                        vol_sum += qty;
                        val_sum += cost;
                        eco.total_trades++;
                    }
                }

                bid.qty -= qty;
                ask.qty -= qty;
                if (bid.qty <= 0.01f) bi++;
                if (ask.qty <= 0.01f) ai++;
                if (qty <= 0.01f) { bi++; ai++; }
            }

            // Adjust beliefs of unmatched traders (shift bids up, asks down).
            for (int k = bi; k < bk.num_bids; k++)
            {
                bk.unmet_demand += bk.bids[k].qty;
                int aid = bk.bids[k].agent_id;
                if (aid >= 0)
                {
                    Agent* ag = &eco.agents[aid];
                    ag.belief_lo[g] = clampf(ag.belief_lo[g] * 1.04f, 0.5f, 350.0f);
                    ag.belief_hi[g] = clampf(ag.belief_hi[g] * 1.06f, ag.belief_lo[g] + 0.5f, 400.0f);
                }
            }
            for (int k = ai; k < bk.num_asks; k++)
            {
                bk.unmet_supply += bk.asks[k].qty;
                int aid = bk.asks[k].agent_id;
                if (aid >= 0)
                {
                    Agent* ag = &eco.agents[aid];
                    ag.belief_lo[g] = clampf(ag.belief_lo[g] * 0.94f, 0.5f, 350.0f);
                    ag.belief_hi[g] = clampf(ag.belief_hi[g] * 0.96f, ag.belief_lo[g] + 0.5f, 400.0f);
                }
            }

            if (vol_sum > 0.05f)
            {
                bk.clearing_price = val_sum / vol_sum;
                bk.ema_price = 0.70f * bk.ema_price + 0.30f * bk.clearing_price;
                bk.traded_vol = vol_sum;
                eco.total_volume_value += val_sum;
            }
            else if (bk.unmet_demand > bk.unmet_supply)
            {
                bk.ema_price = clampf(bk.ema_price * 1.03f, 0.5f, 400.0f);
            }
            else if (bk.unmet_supply > bk.unmet_demand)
            {
                bk.ema_price = clampf(bk.ema_price * 0.97f, 0.5f, 400.0f);
            }
        }
    }
}

fn void step_caravans(EconomyState* eco)
{
    for (int c = 0; c < NUM_CARAVANS; c++)
    {
        Caravan* cv = &eco.caravans[c];
        if (cv.travel_rem > 0)
        {
            cv.travel_rem--;
            if (cv.travel_rem > 0) continue;

            // Arrived at destination town: liquidate cargo across deficit agents.
            cv.cur_town = cv.dst_town;
            Town* tw = &eco.towns[cv.cur_town];
            int g = cv.good_id;
            float sell_px = tw.books[g].ema_price * (1.0f - tw.tax_rate[g]);
            float sold_rev = 0.0f;
            float rem_qty = cv.cargo_qty;

            int base_a = cv.cur_town * AGENTS_PER_TOWN;
            for (int off = 0; off < AGENTS_PER_TOWN && rem_qty > 0.05f; off++)
            {
                Agent* ag = &eco.agents[base_a + off];
                float need = ag.target[g] - ag.inv[g];
                if (need > 0.1f && ag.cash > sell_px * 0.2f)
                {
                    float q = (need < rem_qty) ? need : rem_qty;
                    float max_q = (ag.cash * 0.6f) / sell_px;
                    if (q > max_q) q = max_q;
                    if (q > 0.05f)
                    {
                        float rev = q * sell_px;
                        ag.cash -= rev;
                        ag.inv[g] += q;
                        rem_qty -= q;
                        sold_rev += rev;
                    }
                }
            }

            // Sell any remaining cargo at wholesale clearing discount.
            if (rem_qty > 0.05f)
            {
                sold_rev += rem_qty * sell_px * 0.88f;
            }
            cv.cash += sold_rev;
            cv.total_profit += (sold_rev - cv.buy_cost);
            cv.cargo_qty = 0.0f;
            cv.good_id = -1;
        }

        // Select best spatial arbitrage route from cv.cur_town.
        int best_dst = -1;
        int best_good = -1;
        float best_margin = 2.0f;
        int src = cv.cur_town;

        for (int dst = 0; dst < NUM_TOWNS; dst++)
        {
            if (dst == src) continue;
            float t_cost = eco.road_dist[src * NUM_TOWNS + dst];
            for (int g = 0; g < NUM_GOODS; g++)
            {
                float p_src = eco.towns[src].books[g].ema_price;
                float p_dst = eco.towns[dst].books[g].ema_price * (1.0f - eco.towns[dst].tax_rate[g]);
                float margin = p_dst - p_src - t_cost * 0.8f;
                if (margin > best_margin)
                {
                    best_margin = margin;
                    best_dst = dst;
                    best_good = g;
                }
            }
        }

        if (best_dst >= 0 && best_good >= 0 && cv.cash > 20.0f)
        {
            float buy_px = eco.towns[src].books[best_good].ema_price;
            float max_budget = cv.cash * 0.5f;
            float target_qty = max_budget / buy_px;
            if (target_qty > 18.0f) target_qty = 18.0f;

            float bought = 0.0f;
            float spent = 0.0f;
            int base_a = src * AGENTS_PER_TOWN;
            for (int off = 0; off < AGENTS_PER_TOWN && bought < target_qty; off++)
            {
                Agent* ag = &eco.agents[base_a + off];
                float avail = ag.inv[best_good] - ag.target[best_good] * 0.7f;
                if (avail > 0.2f)
                {
                    float q = target_qty - bought;
                    if (avail < q) q = avail;
                    float cost = q * buy_px;
                    ag.inv[best_good] -= q;
                    ag.cash += cost;
                    bought += q;
                    spent += cost;
                }
            }

            if (bought > 0.5f)
            {
                float dist = eco.road_dist[src * NUM_TOWNS + best_dst];
                int ticks = (int)(dist + 0.5f);
                if (ticks < 1) ticks = 1;
                cv.cash -= spent;
                cv.buy_cost = spent;
                cv.cargo_qty = bought;
                cv.good_id = best_good;
                cv.dst_town = best_dst;
                cv.travel_rem = ticks;
            }
        }
    }
}

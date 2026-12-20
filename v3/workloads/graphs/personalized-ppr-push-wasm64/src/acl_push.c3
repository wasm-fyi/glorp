module acl_push;
import graph;

const uint MAP_CAP = 4096; // power of 2; sublinear sparse map for support << MAX_V
const uint MAP_MASK = MAP_CAP - 1;
const uint QUEUE_CAP = 4096;
const uint QUEUE_MASK = QUEUE_CAP - 1;

struct SparseSlot
{
    uint key;       // vertex_id + 1 (0 = empty)
    uint stamp;     // epoch stamp for O(1) logical clear
    double est_p;   // PPR estimate p[u]
    double res_r;   // residual r[u]
    char in_queue;
}

struct SupportItem
{
    uint v;
    float norm_p;   // p[v] / deg(v)
    double est_p;
}

struct PprResult
{
    uint support_size;
    uint push_count;
    uint best_cluster_size;
    double min_conductance;
    double p_mass_sum;
    double r_mass_sum;
    ulong support_hash;
}

SparseSlot[MAP_CAP] g_slots;
uint g_epoch = 1;
uint[QUEUE_CAP] g_fifo;
SupportItem[graph::MAX_V] g_support;
char[graph::MAX_V] g_in_cut;

fn uint hash_u32(uint k) @inline
{
    k ^= k >> 16;
    k *= 0x85ebca6bU;
    k ^= k >> 13;
    k *= 0xc2b2ae35U;
    k ^= k >> 16;
    return k;
}

// Lookup or insert vertex v in sparse map (sublinear O(1) average)
fn SparseSlot* get_or_insert_slot(uint v) @inline
{
    uint target_key = v + 1;
    uint idx = hash_u32(target_key) & MAP_MASK;
    for (uint probe = 0; probe < MAP_CAP; probe++)
    {
        SparseSlot* s = &g_slots[idx];
        if (s.stamp != g_epoch)
        {
            s.stamp = g_epoch;
            s.key = target_key;
            s.est_p = 0.0;
            s.res_r = 0.0;
            s.in_queue = 0;
            return s;
        }
        if (s.key == target_key) return s;
        idx = (idx + 1) & MAP_MASK;
    }
    return &g_slots[0];
}

fn void reset_sparse_state()
{
    g_epoch += 1;
    if (g_epoch == 0)
    {
        for (uint i = 0; i < MAP_CAP; i++) g_slots[i].stamp = 0;
        g_epoch = 1;
    }
}

// Andersen-Chung-Lang (2006) local forward push + sweep cut
fn PprResult run_acl_ppr(graph::CsrGraph* g, uint seed_v, double alpha, double r_max)
{
    reset_sparse_state();

    uint q_head = 0;
    uint q_tail = 0;

    SparseSlot* seed_slot = get_or_insert_slot(seed_v);
    seed_slot.res_r = 1.0;
    if (g.deg[seed_v] > 0 && 1.0 >= r_max * (double)g.deg[seed_v])
    {
        seed_slot.in_queue = 1;
        g_fifo[q_tail & QUEUE_MASK] = seed_v;
        q_tail += 1;
    }

    uint pushes = 0;
    double half_one_minus_alpha = 0.5 * (1.0 - alpha);

    while (q_head != q_tail)
    {
        uint u = g_fifo[q_head & QUEUE_MASK];
        q_head += 1;
        pushes += 1;

        SparseSlot* su = get_or_insert_slot(u);
        su.in_queue = 0;

        double ru = su.res_r;
        uint du = g.deg[u];
        if (du == 0 || ru < r_max * (double)du) continue;

        // ACL lazy random walk push:
        // p[u] += alpha * r[u]
        // r[u] = ((1 - alpha) / 2) * r[u]
        // r[v] += ((1 - alpha) / (2 * deg(u))) * r[u]
        su.est_p += alpha * ru;
        double self_r = half_one_minus_alpha * ru;
        su.res_r = self_r;
        double push_val = half_one_minus_alpha * ru / (double)du;

        uint e_lo = g.offsets[u];
        uint e_hi = g.offsets[u + 1];
        for (uint e = e_lo; e < e_hi; e++)
        {
            uint v = g.dst[e];
            SparseSlot* sv = get_or_insert_slot(v);
            sv.res_r += push_val;
            double thresh = r_max * (double)g.deg[v];
            if (sv.in_queue == 0 && sv.res_r >= thresh && (q_tail - q_head) < QUEUE_CAP)
            {
                sv.in_queue = 1;
                g_fifo[q_tail & QUEUE_MASK] = v;
                q_tail += 1;
            }
        }

        if (su.res_r >= r_max * (double)du && (q_tail - q_head) < QUEUE_CAP)
        {
            su.in_queue = 1;
            g_fifo[q_tail & QUEUE_MASK] = u;
            q_tail += 1;
        }
    }

    // Gather non-zero support from sparse map & compute degree-normalized scores
    uint sup_n = 0;
    double p_sum = 0.0;
    double r_sum = 0.0;

    for (uint i = 0; i < MAP_CAP; i++)
    {
        if (g_slots[i].stamp == g_epoch)
        {
            r_sum += g_slots[i].res_r;
            if (g_slots[i].est_p > 0.0)
            {
                p_sum += g_slots[i].est_p;
                uint v = g_slots[i].key - 1;
                uint d = g.deg[v];
                double norm = (d > 0) ? (g_slots[i].est_p / (double)d) : g_slots[i].est_p;
                g_support[sup_n] = { v, (float)norm, g_slots[i].est_p };
                sup_n += 1;
            }
        }
    }

    // Insertion sort support vertices in descending order of p[v] / deg(v)
    for (uint i = 1; i < sup_n; i++)
    {
        SupportItem key = g_support[i];
        uint j = i;
        while (j > 0 && (g_support[j - 1].norm_p < key.norm_p ||
                         (g_support[j - 1].norm_p == key.norm_p && g_support[j - 1].v > key.v)))
        {
            g_support[j] = g_support[j - 1];
            j -= 1;
        }
        g_support[j] = key;
    }

    // Sweep cut to find minimum conductance local cluster
    ulong cur_vol = 0;
    long cur_cut = 0;
    double best_phi = 1.0;
    uint best_k = (sup_n > 0) ? 1 : 0;

    for (uint k = 0; k < sup_n; k++)
    {
        uint u = g_support[k].v;
        uint du = g.deg[u];
        cur_vol += (ulong)du;
        cur_cut += (long)du;

        uint e_lo = g.offsets[u];
        uint e_hi = g.offsets[u + 1];
        for (uint e = e_lo; e < e_hi; e++)
        {
            uint nb = g.dst[e];
            if (g_in_cut[nb] != 0)
            {
                cur_cut -= 2;
            }
        }
        g_in_cut[u] = 1;

        ulong rem_vol = g.total_volume - cur_vol;
        ulong denom = (cur_vol < rem_vol) ? cur_vol : rem_vol;
        if (denom > 0)
        {
            double phi = (double)cur_cut / (double)denom;
            if (phi < best_phi)
            {
                best_phi = phi;
                best_k = k + 1;
            }
        }
    }
    for (uint k = 0; k < sup_n; k++)
    {
        g_in_cut[g_support[k].v] = 0;
    }

    // SIMD128 f32x4 quantization & accumulation over top support scores
    float[<4>] v_acc = { 0.0f, 0.0f, 0.0f, 0.0f };
    float[<4>] v_scale = { 100000.0f, 100000.0f, 100000.0f, 100000.0f };
    uint s_idx = 0;
    for (; s_idx + 4 <= sup_n; s_idx += 4)
    {
        float[<4>] vp = {
            g_support[s_idx].norm_p,
            g_support[s_idx + 1].norm_p,
            g_support[s_idx + 2].norm_p,
            g_support[s_idx + 3].norm_p
        };
        v_acc += vp * v_scale;
    }
    int[<4>] vi = (int[<4>])v_acc;
    ulong h = 14695981039346656037UL;
    for (int lane = 0; lane < 4; lane++)
    {
        h = (h ^ (ulong)(uint)vi[lane]) * 1099511628211UL;
    }
    for (uint k = 0; k < best_k && k < 64; k++)
    {
        h = (h ^ (ulong)g_support[k].v) * 1099511628211UL;
    }

    PprResult res;
    res.support_size = sup_n;
    res.push_count = pushes;
    res.best_cluster_size = best_k;
    res.min_conductance = best_phi;
    res.p_mass_sum = p_sum;
    res.r_mass_sum = r_sum;
    res.support_hash = h;
    return res;
}

module main;
import graph;
import acl_push;

graph::CsrGraph g_graph;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    for (int i = 0; i < 8; i++)
    {
        h = (h ^ (v & 0xFFUL)) * 1099511628211UL;
        v >>= 8;
    }
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    ulong acc = 0x41434C5F50505232UL; // "ACL_PPR2"

    // Graph 0: 1536-node 12-cluster SBM
    graph::gen_clustered_sbm(&g_graph, 1536, 12, 0x123456789ABCDEF0UL);
    double[2] alphas = { 0.15, 0.25 };
    double[2] rmaxs = { 0.00025, 0.00010 };

    for (uint s = 0; s < 6; s++)
    {
        uint seed_v = (s * 241) % g_graph.num_v;
        for (int ai = 0; ai < 2; ai++)
        {
            acl_push::PprResult res = acl_push::run_acl_ppr(&g_graph, seed_v, alphas[ai], rmaxs[ai]);
            acc = fnv1a_u64(acc, ((ulong)res.support_size << 32) | (ulong)res.push_count);
            acc = fnv1a_u64(acc, ((ulong)res.best_cluster_size << 32) | (ulong)(long)(res.min_conductance * 1000000.0));
            acc = fnv1a_u64(acc, (ulong)(long)((res.p_mass_sum + res.r_mass_sum) * 1000000.0));
            acc = fnv1a_u64(acc, res.support_hash);
        }
    }

    // Graph 1: 1280-node scale-free Barabasi-Albert network
    graph::gen_triadic_ba(&g_graph, 1280, 4, 0xCAFEBABE11223344UL);
    for (uint s = 0; s < 4; s++)
    {
        uint seed_v = (s * 179 + 5) % g_graph.num_v;
        acl_push::PprResult res = acl_push::run_acl_ppr(&g_graph, seed_v, 0.15, 0.00015);
        acc = fnv1a_u64(acc, ((ulong)res.support_size << 32) | (ulong)res.push_count);
        acc = fnv1a_u64(acc, ((ulong)res.best_cluster_size << 32) | (ulong)(long)(res.min_conductance * 1000000.0));
        acc = fnv1a_u64(acc, res.support_hash);
    }

    return acc;
}

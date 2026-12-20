module main;
import tech_tree;
import search;
import scenarios;

fn ulong benchmark() @export("benchmark") {
    ulong h = tech_tree::FNV_OFFSET;

    for (int i = 0; i < scenarios::NUM_SCENARIOS; i++) {
        search::GoalSpec g = scenarios::get_scenario(i);
        search::SearchResult res = search::solve_build_order(g);
        if (!res.valid_replay || res.plan_len == 0) {
            return 0xDEAD0000UL | (ulong)i;
        }

        h = tech_tree::fnv1a_u64(h, (ulong)res.best_makespan);
        h = tech_tree::fnv1a_u64(h, (ulong)res.nodes_visited);
        h = tech_tree::fnv1a_u64(h, (ulong)res.nodes_pruned);
        h = tech_tree::fnv1a_u64(h, (ulong)res.plan_len);
        for (uint j = 0; j < res.plan_len; j++) {
            h = tech_tree::fnv1a_u64(h, (ulong)res.plan[j]);
        }
    }

    return h;
}

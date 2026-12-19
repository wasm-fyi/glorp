#include "cbs.h"
#include "glorp_shim.h"
#include "xxhash.h"

typedef struct {
    AgentPath paths[MAX_AGENTS];
} JointPlan;

static int compute_soc(const AgentPath *paths, int num_agents) {
    int soc = 0;
    for (int a = 0; a < num_agents; a++) {
        soc += (paths[a].len > 0) ? (paths[a].len - 1) : 0;
    }
    return soc;
}

static int find_conflicts(
    const AgentPath *paths,
    int num_agents,
    CbsConflict *first_out
) {
    int max_len = 0;
    for (int a = 0; a < num_agents; a++) {
        if (paths[a].len > max_len) max_len = paths[a].len;
    }

    int count = 0;
    first_out->valid = 0;

    for (int t = 1; t < max_len; t++) {
        for (int i = 0; i < num_agents; i++) {
            int ui = (t - 1 < paths[i].len) ? paths[i].cells[t - 1] : paths[i].cells[paths[i].len - 1];
            int vi = (t < paths[i].len) ? paths[i].cells[t] : paths[i].cells[paths[i].len - 1];
            for (int j = i + 1; j < num_agents; j++) {
                int uj = (t - 1 < paths[j].len) ? paths[j].cells[t - 1] : paths[j].cells[paths[j].len - 1];
                int vj = (t < paths[j].len) ? paths[j].cells[t] : paths[j].cells[paths[j].len - 1];

                if (vi == vj) {
                    count++;
                    if (!first_out->valid) {
                        first_out->valid = 1;
                        first_out->a1 = i;
                        first_out->a2 = j;
                        first_out->kind = 0;
                        first_out->u = vi;
                        first_out->v = vi;
                        first_out->t = t;
                    }
                } else if (ui == vj && uj == vi) {
                    count++;
                    if (!first_out->valid) {
                        first_out->valid = 1;
                        first_out->a1 = i;
                        first_out->a2 = j;
                        first_out->kind = 1;
                        first_out->u = ui;
                        first_out->v = vi;
                        first_out->t = t;
                    }
                }
            }
        }
    }
    return count;
}

uint64_t cbs_solve_scenario(int scenario_id) {
    WarehouseMap *map = (WarehouseMap *)glorp_calloc(1, sizeof(WarehouseMap));
    warehouse_build_scenario(scenario_id, map);

    JointPlan *pool = (JointPlan *)glorp_calloc(MAX_CT_NODES, sizeof(JointPlan));
    gc_cbs_reset(MAX_CT_NODES, MAX_CT_NODES);

    int next_node_id = 0;
    JointPlan *root = &pool[next_node_id++];
    for (int a = 0; a < map->num_agents; a++) {
        root->paths[a].len = 0;
    }
    for (int a = 0; a < map->num_agents; a++) {
        if (!spacetime_astar_plan(map, a, NULL, 0, root->paths, map->num_agents, &root->paths[a])) {
            root->paths[a].len = 1;
            root->paths[a].cells[0] = (uint16_t)map->starts[a];
        }
    }

    CbsConflict root_conf;
    int root_ccnt = find_conflicts(root->paths, map->num_agents, &root_conf);
    int root_cost = compute_soc(root->paths, map->num_agents);
    gc_cbs_push_root(0, root_cost, root_ccnt);

    int best_node_id = 0;
    int best_conflicts = root_ccnt;
    int best_cost = root_cost;

    CbsConstraint cbuf[MAX_AGENT_CONSTRAINTS];
    for (int i = 0; i < MAX_AGENT_CONSTRAINTS; i++) {
        cbuf[i].kind = cbuf[i].u = cbuf[i].v = cbuf[i].t = 0;
    }

    while (gc_cbs_heap_size() > 0 && next_node_id + 2 <= MAX_CT_NODES) {
        int cur_id = gc_cbs_pop();
        if (cur_id < 0) break;

        JointPlan *cur = &pool[cur_id];
        CbsConflict conf;
        int ccnt = find_conflicts(cur->paths, map->num_agents, &conf);
        int cur_cost = compute_soc(cur->paths, map->num_agents);

        if (ccnt < best_conflicts || (ccnt == best_conflicts && cur_cost < best_cost)) {
            best_conflicts = ccnt;
            best_cost = cur_cost;
            best_node_id = cur_id;
        }

        if (ccnt == 0) {
            best_node_id = cur_id;
            break;
        }

        int branches[2] = {conf.a1, conf.a2};
        for (int b = 0; b < 2; b++) {
            int agent = branches[b];
            int u = (conf.kind == 0) ? conf.v : ((b == 0) ? conf.u : conf.v);
            int v = (conf.kind == 0) ? conf.v : ((b == 0) ? conf.v : conf.u);

            int ncons = gc_cbs_extract_constraints(cur_id, agent, (int32_t *)cbuf, MAX_AGENT_CONSTRAINTS - 1);
            cbuf[ncons].kind = conf.kind;
            cbuf[ncons].u = u;
            cbuf[ncons].v = v;
            cbuf[ncons].t = conf.t;
            ncons++;

            int cid = next_node_id;
            JointPlan *child = &pool[cid];
            *child = *cur;

            if (!spacetime_astar_plan(map, agent, cbuf, ncons, child->paths, map->num_agents, &child->paths[agent])) {
                continue;
            }
            next_node_id++;

            CbsConflict c_conf;
            int child_ccnt = find_conflicts(child->paths, map->num_agents, &c_conf);
            int child_cost = compute_soc(child->paths, map->num_agents);

            gc_cbs_push_child(cur_id, cid, agent, conf.kind, u, v, conf.t, child_cost, child_ccnt);
        }
    }

    uint64_t path_hash = XXH64(&pool[best_node_id], sizeof(AgentPath) * (size_t)map->num_agents, 0xCB5001ULL ^ (uint64_t)scenario_id);
    uint64_t gc_hash = gc_cbs_digest(best_node_id);

    glorp_free(pool);
    glorp_free(map);
    return glorp_fnv1a64_u64(path_hash, gc_hash);
}

module dbscan;

import kdtree;

const int LABEL_UNVISITED = 0;
const int LABEL_NOISE = -1;

struct DbscanResult {
    uint num_clusters;
    uint core_count;
    uint border_count;
    uint noise_count;
    uint kd_nodes;
}

struct DbscanWorkspace {
    kdtree::KdTree tree;
    int[kdtree::MAX_POINTS] labels;
    char[kdtree::MAX_POINTS] is_core;
    char[kdtree::MAX_POINTS] in_queue;
    uint[kdtree::MAX_POINTS] bfs_queue;
    uint[kdtree::MAX_POINTS] nbr_buf;
    uint[kdtree::MAX_POINTS] seed_buf;
}

fn uint brute_force_radius_count(float* pts, uint n, uint dims, uint q_idx, float eps_sq) {
    float* q = &pts[q_idx * dims];
    uint cnt = 0;
    for (uint i = 0; i < n; i++) {
        if (kdtree::point_dist_sq(&pts[i * dims], q, dims) <= eps_sq) {
            cnt++;
        }
    }
    return cnt;
}

fn bool verify_kdtree_exact(DbscanWorkspace* ws, float* pts, uint n, uint dims, float eps_sq) {
    uint step = n > 32 ? n / 32 : 1;
    for (uint i = 0; i < n; i += step) {
        uint kd_cnt = kdtree::kdtree_query_radius(&ws.tree, pts, i, eps_sq, &ws.nbr_buf, kdtree::MAX_POINTS);
        uint bf_cnt = brute_force_radius_count(pts, n, dims, i, eps_sq);
        if (kd_cnt != bf_cnt) return false;
    }
    return true;
}

fn DbscanResult run_dbscan(DbscanWorkspace* ws, float* pts, uint n, uint dims, float eps, uint min_pts) {
    float eps_sq = eps * eps;
    kdtree::kdtree_build(&ws.tree, pts, n, dims);

    for (uint i = 0; i < n; i++) {
        ws.labels[i] = LABEL_UNVISITED;
        ws.is_core[i] = 0;
        ws.in_queue[i] = 0;
    }

    int cluster_id = 0;
    for (uint i = 0; i < n; i++) {
        if (ws.labels[i] != LABEL_UNVISITED) continue;

        uint seed_cnt = kdtree::kdtree_query_radius(&ws.tree, pts, i, eps_sq, &ws.seed_buf, kdtree::MAX_POINTS);
        if (seed_cnt < min_pts) {
            ws.labels[i] = LABEL_NOISE;
            continue;
        }

        cluster_id++;
        ws.labels[i] = cluster_id;
        ws.is_core[i] = 1;

        uint q_head = 0;
        uint q_tail = 0;
        for (uint k = 0; k < seed_cnt; k++) {
            uint nb = ws.seed_buf[k];
            if (nb == i) continue;
            if (ws.labels[nb] == LABEL_NOISE) {
                ws.labels[nb] = cluster_id;
            } else if (ws.labels[nb] == LABEL_UNVISITED) {
                ws.labels[nb] = cluster_id;
                if (ws.in_queue[nb] == 0) {
                    ws.in_queue[nb] = 1;
                    ws.bfs_queue[q_tail++] = nb;
                }
            }
        }

        while (q_head < q_tail) {
            uint curr = ws.bfs_queue[q_head++];
            uint nbr_cnt = kdtree::kdtree_query_radius(&ws.tree, pts, curr, eps_sq, &ws.nbr_buf, kdtree::MAX_POINTS);
            if (nbr_cnt >= min_pts) {
                ws.is_core[curr] = 1;
                for (uint k = 0; k < nbr_cnt; k++) {
                    uint nb = ws.nbr_buf[k];
                    if (ws.labels[nb] == LABEL_NOISE) {
                        ws.labels[nb] = cluster_id;
                    } else if (ws.labels[nb] == LABEL_UNVISITED) {
                        ws.labels[nb] = cluster_id;
                        if (ws.in_queue[nb] == 0) {
                            ws.in_queue[nb] = 1;
                            ws.bfs_queue[q_tail++] = nb;
                        }
                    }
                }
            }
        }
    }

    DbscanResult res;
    res.num_clusters = (uint)cluster_id;
    res.core_count = 0;
    res.border_count = 0;
    res.noise_count = 0;
    res.kd_nodes = ws.tree.n_nodes;
    for (uint i = 0; i < n; i++) {
        if (ws.labels[i] == LABEL_NOISE) {
            res.noise_count++;
        } else if (ws.is_core[i] != 0) {
            res.core_count++;
        } else {
            res.border_count++;
        }
    }
    return res;
}

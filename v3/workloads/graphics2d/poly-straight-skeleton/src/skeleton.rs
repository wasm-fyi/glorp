use crate::events::{enqueue_events_for_vertex, EventKind, EventQueue};
use crate::geometry::{point_on_active_edge_at_time, OriginalEdge};
use crate::lav::Slav;
use glam::DVec2;
use std::collections::BinaryHeap;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NodeKind {
    Boundary,
    EdgeCollapse,
    SplitNode,
    Peak,
}

#[derive(Clone, Copy, Debug)]
pub struct SkeletonNode {
    pub id: usize,
    pub pos: DVec2,
    pub time: f64,
    pub kind: NodeKind,
}

/// Directed straight-skeleton arc traced from `from` (lower time) to `to` (higher time),
/// separating `left_edge` (edge_in of the sweeping vertex) and `right_edge` (edge_out).
#[derive(Clone, Copy, Debug)]
pub struct SkeletonArc {
    pub from: usize,
    pub to: usize,
    pub left_edge: usize,
    pub right_edge: usize,
    pub is_ridge: bool,
}

pub struct StraightSkeleton {
    pub edges: Vec<OriginalEdge>,
    pub nodes: Vec<SkeletonNode>,
    pub arcs: Vec<SkeletonArc>,
    pub edge_events_processed: u32,
    pub split_events_processed: u32,
    pub peak_collapses: u32,
    pub max_height: f64,
}

/// Polygon specification: outer CCW ring + optional CW inner hole rings, with per-edge weights.
pub struct WeightedPolygon {
    pub name: &'static str,
    pub outer: Vec<DVec2>,
    pub outer_weights: Vec<f64>,
    pub holes: Vec<(Vec<DVec2>, Vec<f64>)>,
}

/// Runs the full Aichholzer & Aurenhammer / Felkel-Obdržálek wavefront Straight Skeleton solver
/// over a weighted polygon (supporting non-convex contours, asymmetric edge pitches, and inner holes).
pub fn compute_straight_skeleton(poly: &WeightedPolygon) -> StraightSkeleton {
    let mut slav = Slav::new();
    let mut nodes: Vec<SkeletonNode> = Vec::new();
    let mut arcs: Vec<SkeletonArc> = Vec::new();
    let mut queue: EventQueue = BinaryHeap::new();

    // 1. Register boundary nodes and outer CCW LAV
    let mut outer_snodes = Vec::with_capacity(poly.outer.len());
    for &pt in &poly.outer {
        let nid = nodes.len();
        nodes.push(SkeletonNode {
            id: nid,
            pos: pt,
            time: 0.0,
            kind: NodeKind::Boundary,
        });
        outer_snodes.push(nid);
    }
    let outer_vids = slav.add_ring(&poly.outer, &poly.outer_weights, &outer_snodes);

    // 2. Register inner CW hole rings as independent LAVs in the SLAV
    let mut all_initial_vids: Vec<usize> = outer_vids.into_iter().collect();
    for (hole_pts, hole_w) in &poly.holes {
        let mut h_snodes = Vec::with_capacity(hole_pts.len());
        for &pt in hole_pts {
            let nid = nodes.len();
            nodes.push(SkeletonNode {
                id: nid,
                pos: pt,
                time: 0.0,
                kind: NodeKind::Boundary,
            });
            h_snodes.push(nid);
        }
        let hvids = slav.add_ring(hole_pts, hole_w, &h_snodes);
        all_initial_vids.extend(hvids);
    }

    // 3. Populate initial edge + split events
    for &vid in &all_initial_vids {
        enqueue_events_for_vertex(&slav, &mut queue, vid, 0.0);
    }

    let mut current_time = 0.0f64;
    let mut edge_events_processed = 0u32;
    let mut split_events_processed = 0u32;
    let mut peak_collapses = 0u32;
    let mut max_height = 0.0f64;

    let max_iterations = (slav.edges.len() * 32).max(256);
    let mut iters = 0usize;

    // 4. Wavefront event loop
    while let Some(std::cmp::Reverse(ev)) = queue.pop() {
        iters += 1;
        if iters > max_iterations {
            break;
        }
        let t = ev.time.into_inner();
        if t < current_time - 1e-5 {
            continue;
        }

        match ev.kind {
            EventKind::Edge { va, vb } => {
                if slav.vertices[va].processed || slav.vertices[vb].processed {
                    continue;
                }
                if slav.vertices[va].next != vb || slav.vertices[vb].prev != va {
                    continue;
                }

                current_time = current_time.max(t);
                if current_time > max_height {
                    max_height = current_time;
                }

                let rlen = slav.ring_len(va);
                if rlen <= 2 {
                    // Terminal 2-vertex ridge collapse
                    let a_node = slav.vertices[va].skel_node;
                    let b_node = slav.vertices[vb].skel_node;
                    let e_ab = slav.vertices[va].edge_out;
                    let e_ba = slav.vertices[vb].edge_out;
                    arcs.push(SkeletonArc {
                        from: a_node,
                        to: b_node,
                        left_edge: e_ba,
                        right_edge: e_ab,
                        is_ridge: true,
                    });
                    slav.vertices[va].processed = true;
                    slav.vertices[vb].processed = true;
                    peak_collapses += 1;
                    continue;
                }

                if rlen == 3 {
                    // Terminal 3-vertex roof peak collapse: all three bisectors meet at ev.pos
                    let vc = slav.vertices[vb].next;
                    let peak_id = nodes.len();
                    nodes.push(SkeletonNode {
                        id: peak_id,
                        pos: ev.pos,
                        time: current_time,
                        kind: NodeKind::Peak,
                    });
                    for &vid in &[va, vb, vc] {
                        let v = &slav.vertices[vid];
                        arcs.push(SkeletonArc {
                            from: v.skel_node,
                            to: peak_id,
                            left_edge: v.edge_in,
                            right_edge: v.edge_out,
                            is_ridge: true,
                        });
                    }
                    slav.vertices[va].processed = true;
                    slav.vertices[vb].processed = true;
                    slav.vertices[vc].processed = true;
                    peak_collapses += 1;
                    edge_events_processed += 1;
                    continue;
                }

                // General edge event: collapse va and vb into a new active vertex v_new
                let prev_id = slav.vertices[va].prev;
                let next_id = slav.vertices[vb].next;
                let e_in = slav.vertices[va].edge_in;
                let e_out = slav.vertices[vb].edge_out;
                let lav_id = slav.vertices[va].lav_id;
                let a_snode = slav.vertices[va].skel_node;
                let b_snode = slav.vertices[vb].skel_node;
                let a_eout = slav.vertices[va].edge_out;
                let b_ein = slav.vertices[vb].edge_in;

                let new_node = nodes.len();
                nodes.push(SkeletonNode {
                    id: new_node,
                    pos: ev.pos,
                    time: current_time,
                    kind: NodeKind::EdgeCollapse,
                });

                arcs.push(SkeletonArc {
                    from: a_snode,
                    to: new_node,
                    left_edge: e_in,
                    right_edge: a_eout,
                    is_ridge: false,
                });
                arcs.push(SkeletonArc {
                    from: b_snode,
                    to: new_node,
                    left_edge: b_ein,
                    right_edge: e_out,
                    is_ridge: false,
                });

                slav.vertices[va].processed = true;
                slav.vertices[vb].processed = true;

                let v_new = slav.push_vertex(
                    ev.pos,
                    current_time,
                    prev_id,
                    next_id,
                    e_in,
                    e_out,
                    lav_id,
                    new_node,
                );
                slav.vertices[prev_id].next = v_new;
                slav.vertices[next_id].prev = v_new;

                edge_events_processed += 1;
                enqueue_events_for_vertex(&slav, &mut queue, v_new, current_time);
            }

            EventKind::Split {
                reflex_v,
                opp_edge,
                opp_va,
                opp_vb,
            } => {
                if slav.vertices[reflex_v].processed {
                    continue;
                }

                // Find the active edge span on `opp_edge` that actually contains `ev.pos` at `t`
                // (it may still be (opp_va, opp_vb), or shifted if an adjacent vertex collapsed).
                let resolved_pair = if !slav.vertices[opp_va].processed
                    && slav.vertices[opp_va].next == opp_vb
                    && !slav.vertices[opp_vb].processed
                    && slav.vertices[opp_va].edge_out == opp_edge
                    && point_on_active_edge_at_time(
                        ev.pos,
                        &slav.vertices[opp_va].bisector,
                        &slav.vertices[opp_vb].bisector,
                        &slav.edges[opp_edge],
                        t,
                    ) {
                    Some((opp_va, opp_vb))
                } else {
                    // Search currently active vertices whose outgoing edge is `opp_edge`
                    let mut found = None;
                    for u in &slav.vertices {
                        if u.processed || u.edge_out != opp_edge || u.id == reflex_v {
                            continue;
                        }
                        let w = u.next;
                        if w == reflex_v || slav.vertices[w].processed {
                            continue;
                        }
                        if point_on_active_edge_at_time(
                            ev.pos,
                            &u.bisector,
                            &slav.vertices[w].bisector,
                            &slav.edges[opp_edge],
                            t,
                        ) {
                            found = Some((u.id, w));
                            break;
                        }
                    }
                    found
                };

                let (u_id, w_id) = match resolved_pair {
                    Some(pair) => pair,
                    None => continue,
                };

                // Reject degenerate adjacency
                if u_id == reflex_v
                    || w_id == reflex_v
                    || slav.vertices[reflex_v].prev == u_id
                    || slav.vertices[reflex_v].next == w_id
                {
                    continue;
                }

                current_time = current_time.max(t);
                if current_time > max_height {
                    max_height = current_time;
                }

                let rv_prev = slav.vertices[reflex_v].prev;
                let rv_next = slav.vertices[reflex_v].next;
                let rv_ein = slav.vertices[reflex_v].edge_in;
                let rv_eout = slav.vertices[reflex_v].edge_out;
                let rv_snode = slav.vertices[reflex_v].skel_node;
                let old_lav = slav.vertices[reflex_v].lav_id;
                let opp_lav = slav.vertices[u_id].lav_id;

                let split_node = nodes.len();
                nodes.push(SkeletonNode {
                    id: split_node,
                    pos: ev.pos,
                    time: current_time,
                    kind: NodeKind::SplitNode,
                });

                arcs.push(SkeletonArc {
                    from: rv_snode,
                    to: split_node,
                    left_edge: rv_ein,
                    right_edge: rv_eout,
                    is_ridge: false,
                });

                slav.vertices[reflex_v].processed = true;

                // Create two new active vertices at the split point B:
                //   v1: connects rv_prev --(rv_ein)--> v1 --(opp_edge)--> w_id
                //   v2: connects u_id    --(opp_edge)--> v2 --(rv_eout)--> rv_next
                let lav_a = slav.next_lav_id;
                slav.next_lav_id += 1;
                let lav_b = if old_lav == opp_lav {
                    let id = slav.next_lav_id;
                    slav.next_lav_id += 1;
                    id
                } else {
                    // Merging a hole LAV with an outer LAV produces ONE combined LAV
                    lav_a
                };

                let v1 = slav.push_vertex(
                    ev.pos,
                    current_time,
                    rv_prev,
                    w_id,
                    rv_ein,
                    opp_edge,
                    lav_a,
                    split_node,
                );
                let v2 = slav.push_vertex(
                    ev.pos,
                    current_time,
                    u_id,
                    rv_next,
                    opp_edge,
                    rv_eout,
                    lav_b,
                    split_node,
                );

                slav.vertices[rv_prev].next = v1;
                slav.vertices[w_id].prev = v1;

                slav.vertices[u_id].next = v2;
                slav.vertices[rv_next].prev = v2;

                let len1 = slav.relabel_lav(v1, lav_a);
                let len2 = if old_lav == opp_lav {
                    slav.relabel_lav(v2, lav_b)
                } else {
                    len1
                };

                split_events_processed += 1;

                // Cleanly close any degenerate 2-vertex sub-LAV created by the split
                for &(v_chk, len_chk) in &[(v1, len1), (v2, len2)] {
                    if slav.vertices[v_chk].processed {
                        continue;
                    }
                    if len_chk <= 2 {
                        let peer = slav.vertices[v_chk].next;
                        if !slav.vertices[peer].processed && peer != v_chk {
                            arcs.push(SkeletonArc {
                                from: slav.vertices[v_chk].skel_node,
                                to: slav.vertices[peer].skel_node,
                                left_edge: slav.vertices[peer].edge_out,
                                right_edge: slav.vertices[v_chk].edge_out,
                                is_ridge: true,
                            });
                            slav.vertices[peer].processed = true;
                        }
                        slav.vertices[v_chk].processed = true;
                        peak_collapses += 1;
                    } else {
                        enqueue_events_for_vertex(&slav, &mut queue, v_chk, current_time);
                    }
                }
            }
        }
    }

    // 5. Finalize any remaining unprocessed active wavefront vertices (e.g. symmetric simultaneous ridges)
    let fallback_t = (max_height + 0.05).max(current_time);
    for vid in 0..slav.vertices.len() {
        if slav.vertices[vid].processed {
            continue;
        }
        let mut ring = Vec::new();
        let mut cur = vid;
        let limit = slav.vertices.len();
        for _ in 0..limit {
            if slav.vertices[cur].processed {
                break;
            }
            ring.push(cur);
            slav.vertices[cur].processed = true;
            cur = slav.vertices[cur].next;
            if cur == vid {
                break;
            }
        }
        if ring.len() >= 2 {
            let mut centroid = DVec2::ZERO;
            for &r in &ring {
                centroid += slav.vertices[r].bisector.at_time(fallback_t);
            }
            centroid /= ring.len() as f64;
            let cap_id = nodes.len();
            nodes.push(SkeletonNode {
                id: cap_id,
                pos: centroid,
                time: fallback_t,
                kind: NodeKind::Peak,
            });
            for &r in &ring {
                let v = &slav.vertices[r];
                arcs.push(SkeletonArc {
                    from: v.skel_node,
                    to: cap_id,
                    left_edge: v.edge_in,
                    right_edge: v.edge_out,
                    is_ridge: true,
                });
            }
            peak_collapses += 1;
        }
    }

    StraightSkeleton {
        edges: slav.edges,
        nodes,
        arcs,
        edge_events_processed,
        split_events_processed,
        peak_collapses,
        max_height,
    }
}

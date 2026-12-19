/// Lexicographic Breadth-First Search (Lex-BFS) and Perfect Elimination Ordering (PEO) verifier.
pub struct ChordalPeo {
    /// Vertex order sigma[0..n]: reversed Lex-BFS is a PEO iff the graph is chordal.
    pub sigma: Vec<usize>,
    /// Right neighbors R(v) = { u in N(v) : pos[u] > pos[v] }, sorted by pos ascending.
    pub right_nbrs: Vec<Vec<usize>>,
    pub is_chordal: bool,
}

/// Partition-refinement Lex-BFS in O(V + E).
/// Outputs `order` where `order.reverse()` is a candidate PEO.
pub fn lex_bfs(adj: &[Vec<usize>]) -> Vec<usize> {
    let n = adj.len();
    if n == 0 {
        return Vec::new();
    }

    // Doubly-linked class partition structure for O(V + E) Lex-BFS
    // Classes hold contiguous ranges [start, end) in `elems` (a permutation of 0..n).
    let mut elems: Vec<usize> = (0..n).collect();
    let mut loc: Vec<usize> = (0..n).collect();
    let mut class_of = vec![0usize; n];

    struct Class {
        start: usize,
        end: usize,
        prev: usize,
        next: usize,
    }
    const NONE: usize = usize::MAX;
    let mut classes = Vec::with_capacity(n * 2);
    classes.push(Class {
        start: 0,
        end: n,
        prev: NONE,
        next: NONE,
    });
    let mut head_class: usize = 0;

    let mut order = Vec::with_capacity(n);
    let mut visited = vec![false; n];
    let mut split_stamp = vec![0usize];
    let mut new_class_for = vec![NONE];
    let mut cur_stamp = 0usize;

    for _ in 0..n {
        // Skip empty classes at head
        while head_class != NONE && classes[head_class].start == classes[head_class].end {
            head_class = classes[head_class].next;
        }
        if head_class == NONE {
            break;
        }

        // Pop first element v from head_class
        let idx = classes[head_class].start;
        let v = elems[idx];
        classes[head_class].start += 1;
        if classes[head_class].start == classes[head_class].end {
            let nxt = classes[head_class].next;
            if nxt != NONE {
                classes[nxt].prev = NONE;
            }
            head_class = nxt;
        }

        visited[v] = true;
        order.push(v);

        cur_stamp += 1;
        for &u in &adj[v] {
            if visited[u] {
                continue;
            }
            let c = class_of[u];
            if classes[c].start == classes[c].end {
                continue;
            }

            if split_stamp[c] != cur_stamp {
                split_stamp[c] = cur_stamp;
                let new_c = classes.len();
                let prev_c = classes[c].prev;
                let c_start = classes[c].start;
                classes.push(Class {
                    start: c_start,
                    end: c_start,
                    prev: prev_c,
                    next: c,
                });
                split_stamp.push(0);
                new_class_for.push(NONE);
                if prev_c != NONE {
                    classes[prev_c].next = new_c;
                } else {
                    head_class = new_c;
                }
                classes[c].prev = new_c;
                new_class_for[c] = new_c;
            }

            let new_c = new_class_for[c];
            // Move u to the front of class c (which becomes the end of new_c)
            let u_pos = loc[u];
            let swap_pos = classes[c].start;
            if u_pos != swap_pos {
                let w = elems[swap_pos];
                elems[u_pos] = w;
                elems[swap_pos] = u;
                loc[w] = u_pos;
                loc[u] = swap_pos;
            }
            classes[c].start += 1;
            classes[new_c].end += 1;
            class_of[u] = new_c;

            // If original class c became empty, unlink it
            if classes[c].start == classes[c].end {
                let prev_c = classes[c].prev;
                let next_c = classes[c].next;
                if prev_c != NONE {
                    classes[prev_c].next = next_c;
                } else {
                    head_class = next_c;
                }
                if next_c != NONE {
                    classes[next_c].prev = prev_c;
                }
            }
        }
    }

    order
}

/// Compute PEO by reversing Lex-BFS order and verify chordality in O(V + E).
pub fn check_chordal(adj: &[Vec<usize>]) -> ChordalPeo {
    let n = adj.len();
    let mut sigma = lex_bfs(adj);
    sigma.reverse();

    let mut pos = vec![0usize; n];
    for (i, &v) in sigma.iter().enumerate() {
        pos[v] = i;
    }

    let mut right_nbrs = vec![Vec::new(); n];
    for &v in &sigma {
        let pv = pos[v];
        for &u in &adj[v] {
            if pos[u] > pv {
                right_nbrs[v].push(u);
            }
        }
        right_nbrs[v].sort_unstable_by_key(|&u| pos[u]);
    }

    let mut mark = vec![usize::MAX; n];
    let mut is_chordal = true;
    for (step, &v) in sigma.iter().enumerate() {
        let rn = &right_nbrs[v];
        if rn.len() <= 1 {
            continue;
        }
        let u0 = rn[0];
        for &w in &right_nbrs[u0] {
            mark[w] = step;
        }
        for &w in &rn[1..] {
            if mark[w] != step {
                is_chordal = false;
                break;
            }
        }
        if !is_chordal {
            break;
        }
    }

    ChordalPeo {
        sigma,
        right_nbrs,
        is_chordal,
    }
}

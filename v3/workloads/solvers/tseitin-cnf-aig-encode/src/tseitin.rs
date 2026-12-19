use crate::aig::{Aig, AigLit};

pub struct TseitinCnf {
    pub num_vars: u32,
    pub clauses: Vec<Vec<i32>>,
    /// Maps primary input index i -> CNF variable ID (1-based)
    pub pi_to_cnf: Vec<u32>,
}

/// Encodes the cone of influence of `miter_lit` into Tseitin CNF with unit assertion `miter_lit == TRUE`.
pub fn encode_miter_tseitin(aig: &Aig, miter_lit: AigLit) -> TseitinCnf {
    let n_nodes = aig.nodes.len();
    let mut node_to_var = vec![0u32; n_nodes];
    let mut visited = vec![false; n_nodes];
    let mut order = Vec::with_capacity(n_nodes);

    // Iterative DFS cone-of-influence traversal from miter_lit
    let mut stack = Vec::with_capacity(256);
    stack.push((miter_lit.node(), false));
    while let Some((nid, post)) = stack.pop() {
        let idx = nid as usize;
        if post {
            order.push(nid);
            continue;
        }
        if visited[idx] {
            continue;
        }
        visited[idx] = true;
        let node = aig.nodes[idx];
        if idx == 0 || node.is_pi {
            order.push(nid);
            continue;
        }
        stack.push((nid, true));
        if !visited[node.lhs.node() as usize] {
            stack.push((node.lhs.node(), false));
        }
        if !visited[node.rhs.node() as usize] {
            stack.push((node.rhs.node(), false));
        }
    }

    let mut next_var: u32 = 1;
    // Assign CNF variables to PIs first (even if unused in COI, keep mapping clean)
    let mut pi_to_cnf = Vec::with_capacity(aig.pis.len());
    for &pi in &aig.pis {
        let v = next_var;
        next_var += 1;
        node_to_var[pi.node() as usize] = v;
        pi_to_cnf.push(v);
    }

    // Constant FALSE node gets a forced unit variable if referenced
    let const_var = next_var;
    next_var += 1;
    node_to_var[0] = const_var;

    for &nid in &order {
        let idx = nid as usize;
        if node_to_var[idx] == 0 {
            node_to_var[idx] = next_var;
            next_var += 1;
        }
    }

    let to_cnf_lit = |l: AigLit, n2v: &[u32]| -> i32 {
        let v = n2v[l.node() as usize] as i32;
        if l.is_inv() { -v } else { v }
    };

    let mut clauses = Vec::with_capacity(order.len() * 3 + 4);
    // Const FALSE == false => unit clause (~const_var)
    clauses.push(vec![-(const_var as i32)]);

    // For every reachable AND gate: z = x & y
    //   (~z | x), (~z | y), (z | ~x | ~y)
    for &nid in &order {
        let idx = nid as usize;
        let node = aig.nodes[idx];
        if idx == 0 || node.is_pi {
            continue;
        }
        let z = node_to_var[idx] as i32;
        let x = to_cnf_lit(node.lhs, &node_to_var);
        let y = to_cnf_lit(node.rhs, &node_to_var);
        clauses.push(vec![-z, x]);
        clauses.push(vec![-z, y]);
        clauses.push(vec![z, -x, -y]);
    }

    // Assert miter_lit == TRUE
    clauses.push(vec![to_cnf_lit(miter_lit, &node_to_var)]);

    TseitinCnf {
        num_vars: next_var - 1,
        clauses,
        pi_to_cnf,
    }
}

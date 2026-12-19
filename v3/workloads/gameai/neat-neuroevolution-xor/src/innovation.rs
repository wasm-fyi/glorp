use rustc_hash::FxHashMap;

/// Historical marking tracker for NEAT structural mutations within a generation.
pub struct InnovationTable {
    next_innov: u32,
    next_node_id: u32,
    conn_map: FxHashMap<(u32, u32), u32>,
    split_map: FxHashMap<u32, (u32, u32, u32)>,
}

impl InnovationTable {
    pub fn new(initial_nodes: u32, initial_conns: u32) -> Self {
        Self {
            next_innov: initial_conns,
            next_node_id: initial_nodes,
            conn_map: FxHashMap::default(),
            split_map: FxHashMap::default(),
        }
    }

    pub fn clear_generation_cache(&mut self) {
        self.conn_map.clear();
        self.split_map.clear();
    }

    pub fn get_or_create_conn(&mut self, in_node: u32, out_node: u32) -> u32 {
        if let Some(&id) = self.conn_map.get(&(in_node, out_node)) {
            return id;
        }
        let id = self.next_innov;
        self.next_innov += 1;
        self.conn_map.insert((in_node, out_node), id);
        id
    }

    pub fn get_or_create_split(&mut self, old_innov: u32) -> (u32, u32, u32) {
        if let Some(&rec) = self.split_map.get(&old_innov) {
            return rec;
        }
        let new_node = self.next_node_id;
        self.next_node_id += 1;
        let innov1 = self.next_innov;
        let innov2 = self.next_innov + 1;
        self.next_innov += 2;
        let rec = (new_node, innov1, innov2);
        self.split_map.insert(old_innov, rec);
        rec
    }

    pub fn total_innovations(&self) -> u32 {
        self.next_innov
    }

    pub fn total_nodes_allocated(&self) -> u32 {
        self.next_node_id
    }
}

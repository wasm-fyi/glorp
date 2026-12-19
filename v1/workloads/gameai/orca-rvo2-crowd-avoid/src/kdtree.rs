use alloc::vec::Vec;

use crate::orca_types::{left_of, sqr, Agent, Obstacle, RVO_EPSILON};

const MAX_LEAF_SIZE: usize = 10;

#[derive(Clone, Copy)]
struct AgentTreeNode {
    begin: usize,
    end: usize,
    left: usize,
    right: usize,
    min_x: f32,
    max_x: f32,
    min_y: f32,
    max_y: f32,
}

pub struct AgentKdTree {
    indices: Vec<usize>,
    nodes: Vec<AgentTreeNode>,
}

impl AgentKdTree {
    pub fn new() -> Self {
        Self {
            indices: Vec::new(),
            nodes: Vec::new(),
        }
    }

    pub fn build(&mut self, agents: &[Agent]) {
        self.indices.clear();
        self.indices.extend(0..agents.len());
        self.nodes.clear();
        if agents.is_empty() {
            return;
        }
        let max_nodes = 2 * agents.len() + 1;
        self.nodes.resize(
            max_nodes,
            AgentTreeNode {
                begin: 0,
                end: 0,
                left: 0,
                right: 0,
                min_x: 0.0,
                max_x: 0.0,
                min_y: 0.0,
                max_y: 0.0,
            },
        );
        self.build_recursive(agents, 0, agents.len(), 0);
    }

    fn build_recursive(&mut self, agents: &[Agent], begin: usize, end: usize, node_idx: usize) {
        let first_p = agents[self.indices[begin]].pos;
        let mut min_x = first_p.x;
        let mut max_x = first_p.x;
        let mut min_y = first_p.y;
        let mut max_y = first_p.y;

        for &idx in &self.indices[begin + 1..end] {
            let p = agents[idx].pos;
            if p.x < min_x {
                min_x = p.x;
            }
            if p.x > max_x {
                max_x = p.x;
            }
            if p.y < min_y {
                min_y = p.y;
            }
            if p.y > max_y {
                max_y = p.y;
            }
        }

        self.nodes[node_idx].begin = begin;
        self.nodes[node_idx].end = end;
        self.nodes[node_idx].min_x = min_x;
        self.nodes[node_idx].max_x = max_x;
        self.nodes[node_idx].min_y = min_y;
        self.nodes[node_idx].max_y = max_y;

        if end - begin <= MAX_LEAF_SIZE {
            return;
        }

        let is_vertical = (max_x - min_x) > (max_y - min_y);
        let split_val = if is_vertical {
            0.5 * (max_x + min_x)
        } else {
            0.5 * (max_y + min_y)
        };

        let mut left = begin;
        let mut right = end;
        while left < right {
            while left < right {
                let p = agents[self.indices[left]].pos;
                let v = if is_vertical { p.x } else { p.y };
                if v < split_val {
                    left += 1;
                } else {
                    break;
                }
            }
            while right > left {
                let p = agents[self.indices[right - 1]].pos;
                let v = if is_vertical { p.x } else { p.y };
                if v >= split_val {
                    right -= 1;
                } else {
                    break;
                }
            }
            if left < right {
                self.indices.swap(left, right - 1);
                left += 1;
                right -= 1;
            }
        }

        if left == begin {
            left += 1;
        }
        if left == end {
            left -= 1;
        }

        let left_node = node_idx + 1;
        let right_node = node_idx + 2 * (left - begin);
        self.nodes[node_idx].left = left_node;
        self.nodes[node_idx].right = right_node;

        self.build_recursive(agents, begin, left, left_node);
        self.build_recursive(agents, left, end, right_node);
    }

    pub fn query_neighbors(&self, agent: &mut Agent, agents: &[Agent], range_sq: &mut f32) {
        if self.nodes.is_empty() {
            return;
        }
        self.query_recursive(agent, agents, range_sq, 0);
    }

    fn query_recursive(
        &self,
        agent: &mut Agent,
        agents: &[Agent],
        range_sq: &mut f32,
        node_idx: usize,
    ) {
        let node = self.nodes[node_idx];
        if node.end - node.begin <= MAX_LEAF_SIZE {
            for &other_idx in &self.indices[node.begin..node.end] {
                let d_sq = (agent.pos - agents[other_idx].pos).length_squared();
                agent.insert_agent_neighbor(other_idx, d_sq, range_sq);
            }
            return;
        }

        let left = self.nodes[node.left];
        let right = self.nodes[node.right];

        let dist_sq_left = sqr((left.min_x - agent.pos.x).max(0.0))
            + sqr((agent.pos.x - left.max_x).max(0.0))
            + sqr((left.min_y - agent.pos.y).max(0.0))
            + sqr((agent.pos.y - left.max_y).max(0.0));

        let dist_sq_right = sqr((right.min_x - agent.pos.x).max(0.0))
            + sqr((agent.pos.x - right.max_x).max(0.0))
            + sqr((right.min_y - agent.pos.y).max(0.0))
            + sqr((agent.pos.y - right.max_y).max(0.0));

        if dist_sq_left < dist_sq_right {
            if dist_sq_left < *range_sq {
                self.query_recursive(agent, agents, range_sq, node.left);
                if dist_sq_right < *range_sq {
                    self.query_recursive(agent, agents, range_sq, node.right);
                }
            }
        } else if dist_sq_right < *range_sq {
            self.query_recursive(agent, agents, range_sq, node.right);
            if dist_sq_left < *range_sq {
                self.query_recursive(agent, agents, range_sq, node.left);
            }
        }
    }
}

struct ObstTreeNode {
    obst_idx: usize,
    left: Option<usize>,
    right: Option<usize>,
}

pub struct ObstacleKdTree {
    nodes: Vec<ObstTreeNode>,
    root: Option<usize>,
}

impl ObstacleKdTree {
    pub fn new() -> Self {
        Self {
            nodes: Vec::new(),
            root: None,
        }
    }

    pub fn build(&mut self, obstacles: &mut Vec<Obstacle>) {
        self.nodes.clear();
        if obstacles.is_empty() {
            self.root = None;
            return;
        }
        let initial: Vec<usize> = (0..obstacles.len()).collect();
        self.root = self.build_recursive(obstacles, initial);
    }

    fn build_recursive(
        &mut self,
        obstacles: &mut Vec<Obstacle>,
        list: Vec<usize>,
    ) -> Option<usize> {
        if list.is_empty() {
            return None;
        }

        let mut optimal_split = 0usize;
        let mut min_left = list.len();
        let mut min_right = list.len();

        for (i, &oi) in list.iter().enumerate() {
            let mut left_size = 0usize;
            let mut right_size = 0usize;
            let o1 = obstacles[oi];
            let o2 = obstacles[o1.next];

            for (j, &oj) in list.iter().enumerate() {
                if i == j {
                    continue;
                }
                let p1 = obstacles[oj];
                let p2 = obstacles[p1.next];
                let p1_left = left_of(o1.point, o2.point, p1.point);
                let p2_left = left_of(o1.point, o2.point, p2.point);
                if p1_left >= -RVO_EPSILON && p2_left >= -RVO_EPSILON {
                    left_size += 1;
                } else if p1_left <= RVO_EPSILON && p2_left <= RVO_EPSILON {
                    right_size += 1;
                } else {
                    left_size += 1;
                    right_size += 1;
                }
                let cur_pair = (left_size.max(right_size), left_size.min(right_size));
                let best_pair = (min_left.max(min_right), min_left.min(min_right));
                if cur_pair >= best_pair {
                    break;
                }
            }

            let cur_pair = (left_size.max(right_size), left_size.min(right_size));
            let best_pair = (min_left.max(min_right), min_left.min(min_right));
            if cur_pair < best_pair {
                min_left = left_size;
                min_right = right_size;
                optimal_split = i;
            }
        }

        let split_idx = list[optimal_split];
        let o1 = obstacles[split_idx];
        let o2 = obstacles[o1.next];

        let mut left_list = Vec::with_capacity(min_left);
        let mut right_list = Vec::with_capacity(min_right);

        for (j, &oj) in list.iter().enumerate() {
            if j == optimal_split {
                continue;
            }
            let p1 = obstacles[oj];
            let p2 = obstacles[p1.next];
            let p1_left = left_of(o1.point, o2.point, p1.point);
            let p2_left = left_of(o1.point, o2.point, p2.point);

            if p1_left >= -RVO_EPSILON && p2_left >= -RVO_EPSILON {
                left_list.push(oj);
            } else if p1_left <= RVO_EPSILON && p2_left <= RVO_EPSILON {
                right_list.push(oj);
            } else {
                // Split obstacle segment across line o1 -> o2.
                let t = crate::orca_types::det(o2.point - o1.point, p1.point - o1.point)
                    / crate::orca_types::det(o2.point - o1.point, p1.point - p2.point);
                let split_pt = p1.point + (p2.point - p1.point) * t;
                let new_idx = obstacles.len();
                let next_idx = p1.next;
                obstacles.push(Obstacle {
                    point: split_pt,
                    unit_dir: p1.unit_dir,
                    next: next_idx,
                    prev: oj,
                    is_convex: true,
                    id: new_idx,
                });
                obstacles[oj].next = new_idx;
                obstacles[next_idx].prev = new_idx;

                if p1_left > 0.0 {
                    left_list.push(oj);
                    right_list.push(new_idx);
                } else {
                    right_list.push(oj);
                    left_list.push(new_idx);
                }
            }
        }

        let left_node = self.build_recursive(obstacles, left_list);
        let right_node = self.build_recursive(obstacles, right_list);
        let node_id = self.nodes.len();
        self.nodes.push(ObstTreeNode {
            obst_idx: split_idx,
            left: left_node,
            right: right_node,
        });
        Some(node_id)
    }

    pub fn query_neighbors(&self, agent: &mut Agent, obstacles: &[Obstacle], range_sq: f32) {
        if let Some(r) = self.root {
            self.query_recursive(agent, obstacles, range_sq, r);
        }
    }

    fn query_recursive(
        &self,
        agent: &mut Agent,
        obstacles: &[Obstacle],
        range_sq: f32,
        node_idx: usize,
    ) {
        let node = &self.nodes[node_idx];
        let o1 = obstacles[node.obst_idx];
        let o2 = obstacles[o1.next];

        let agent_left = left_of(o1.point, o2.point, agent.pos);
        if agent_left >= 0.0 {
            if let Some(l) = node.left {
                self.query_recursive(agent, obstacles, range_sq, l);
            }
        } else if let Some(r) = node.right {
            self.query_recursive(agent, obstacles, range_sq, r);
        }

        let dist_sq_line = sqr(agent_left) / (o2.point - o1.point).length_squared().max(1e-12);
        if dist_sq_line < range_sq {
            if agent_left < 0.0 {
                agent.insert_obstacle_neighbor(node.obst_idx, obstacles, range_sq);
            }
            if agent_left >= 0.0 {
                if let Some(r) = node.right {
                    self.query_recursive(agent, obstacles, range_sq, r);
                }
            } else if let Some(l) = node.left {
                self.query_recursive(agent, obstacles, range_sq, l);
            }
        }
    }
}

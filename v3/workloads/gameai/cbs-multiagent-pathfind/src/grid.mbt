///|
pub struct AgentTask {
  start : Int
  goal : Int
}

///|
pub struct GridMap {
  width : Int
  height : Int
  blocked : Array[Bool]
  tasks : Array[AgentTask]
  h_tables : Array[Array[Int]] // [agent][cell] exact shortest obstacle-aware distance to goal
}

///|
pub fn GridMap::cell(self : GridMap, x : Int, y : Int) -> Int {
  y * self.width + x
}

///|
pub fn GridMap::is_free(self : GridMap, x : Int, y : Int) -> Bool {
  if x < 0 || y < 0 || x >= self.width || y >= self.height {
    false
  } else {
    !self.blocked[y * self.width + x]
  }
}

///|
pub fn GridMap::compute_heuristics(self : GridMap) -> Unit {
  let n = self.width * self.height
  let inf = 1000000
  self.h_tables.clear()
  let q : @deque.Deque[Int] = @deque.Deque::from_array([], capacity=n)
  let dx = [1, -1, 0, 0]
  let dy = [0, 0, 1, -1]

  for a = 0; a < self.tasks.length(); a = a + 1 {
    let dist = Array::make(n, inf)
    let g = self.tasks[a].goal
    dist[g] = 0
    q.clear()
    q.push_back(g)
    while q.pop_front() is Some(u) {
      let ux = u % self.width
      let uy = u / self.width
      let d_next = dist[u] + 1
      for k = 0; k < 4; k = k + 1 {
        let vx = ux + dx[k]
        let vy = uy + dy[k]
        if self.is_free(vx, vy) {
          let v = vy * self.width + vx
          if d_next < dist[v] {
            dist[v] = d_next
            q.push_back(v)
          }
        }
      }
    }
    self.h_tables.push(dist)
  }
}

///|
pub fn build_scenario(id : Int) -> GridMap {
  if id == 0 {
    // Narrow corridor swap + bypass alcoves (12x7, 4 agents)
    let w = 12
    let h = 7
    let blocked = Array::make(w * h, true)
    for x = 1; x < 11; x = x + 1 {
      blocked[3 * w + x] = false
    }
    // Two passing alcoves
    blocked[2 * w + 4] = false
    blocked[4 * w + 7] = false
    blocked[2 * w + 1] = false
    blocked[4 * w + 10] = false
    let tasks = [
      { start: 3 * w + 1, goal: 3 * w + 10 },
      { start: 3 * w + 10, goal: 3 * w + 1 },
      { start: 2 * w + 1, goal: 4 * w + 10 },
      { start: 4 * w + 10, goal: 2 * w + 1 },
    ]
    let g : GridMap = { width: w, height: h, blocked, tasks, h_tables: [] }
    g.compute_heuristics()
    g
  } else if id == 1 {
    // 4-way central intersection bottleneck (13x13, 8 agents)
    let w = 13
    let h = 13
    let blocked = Array::make(w * h, false)
    for y = 0; y < h; y = y + 1 {
      for x = 0; x < w; x = x + 1 {
        if (x < 5 || x > 7) && (y < 5 || y > 7) {
          // Four corner blocks with outer ring passages
          if x > 0 && x < w - 1 && y > 0 && y < h - 1 {
            if !(x == 3 && y == 3) && !(x == 9 && y == 9) {
              blocked[y * w + x] = true
            }
          }
        }
      }
    }
    let tasks = [
      { start: 6 * w + 1, goal: 6 * w + 11 },
      { start: 6 * w + 11, goal: 6 * w + 1 },
      { start: 1 * w + 6, goal: 11 * w + 6 },
      { start: 11 * w + 6, goal: 1 * w + 6 },
      { start: 5 * w + 2, goal: 7 * w + 10 },
      { start: 7 * w + 10, goal: 5 * w + 2 },
      { start: 2 * w + 7, goal: 10 * w + 5 },
      { start: 10 * w + 5, goal: 2 * w + 7 },
    ]
    let g : GridMap = { width: w, height: h, blocked, tasks, h_tables: [] }
    g.compute_heuristics()
    g
  } else if id == 2 {
    // Warehouse shelving aisles (15x11, 10 agents)
    let w = 15
    let h = 11
    let blocked = Array::make(w * h, false)
    for shelf = 0; shelf < 3; shelf = shelf + 1 {
      let sx = 3 + shelf * 4
      for y = 2; y <= 8; y = y + 1 {
        if y != 5 {
          blocked[y * w + sx] = true
          blocked[y * w + sx + 1] = true
        }
      }
    }
    let tasks = [
      { start: 1 * w + 1, goal: 9 * w + 13 },
      { start: 9 * w + 13, goal: 1 * w + 1 },
      { start: 9 * w + 1, goal: 1 * w + 13 },
      { start: 1 * w + 13, goal: 9 * w + 1 },
      { start: 5 * w + 1, goal: 5 * w + 13 },
      { start: 5 * w + 13, goal: 5 * w + 1 },
      { start: 2 * w + 2, goal: 8 * w + 12 },
      { start: 8 * w + 12, goal: 2 * w + 2 },
      { start: 2 * w + 12, goal: 8 * w + 2 },
      { start: 8 * w + 2, goal: 2 * w + 12 },
    ]
    let g : GridMap = { width: w, height: h, blocked, tasks, h_tables: [] }
    g.compute_heuristics()
    g
  } else {
    // Dense pillar arena (16x16, 12 agents)
    let w = 16
    let h = 16
    let blocked = Array::make(w * h, false)
    for y = 2; y < h - 2; y = y + 3 {
      for x = 2; x < w - 2; x = x + 3 {
        blocked[y * w + x] = true
      }
    }
    let tasks = [
      { start: 1 * w + 1, goal: 14 * w + 14 },
      { start: 14 * w + 14, goal: 1 * w + 1 },
      { start: 1 * w + 14, goal: 14 * w + 1 },
      { start: 14 * w + 1, goal: 1 * w + 14 },
      { start: 7 * w + 1, goal: 8 * w + 14 },
      { start: 8 * w + 14, goal: 7 * w + 1 },
      { start: 1 * w + 7, goal: 14 * w + 8 },
      { start: 14 * w + 8, goal: 1 * w + 7 },
      { start: 4 * w + 1, goal: 11 * w + 14 },
      { start: 11 * w + 14, goal: 4 * w + 1 },
      { start: 1 * w + 11, goal: 14 * w + 4 },
      { start: 14 * w + 4, goal: 1 * w + 11 },
    ]
    let g : GridMap = { width: w, height: h, blocked, tasks, h_tables: [] }
    g.compute_heuristics()
    g
  }
}

// Arena-backed priority min-heap for Fortune sweep-line site and circle events
// with O(1) lazy cancellation of false-alarm circle events.

pub struct SweepEvent {
  is_site : Bool
  y : Double // primary key: descending y (largest y popped first)
  x : Double // tie-breaker: ascending x
  payload : Int // site index if is_site, else arc node index
  cx : Double
  cy : Double
}

pub struct EventQueue {
  events : Array[SweepEvent]
  valid : Array[Bool]
  heap : Array[Int] // event IDs
}

pub fn EventQueue::new() -> EventQueue {
  { events: [], valid: [], heap: [] }
}

fn event_higher_priority(a : SweepEvent, b : SweepEvent) -> Bool {
  if a.y != b.y {
    a.y > b.y
  } else if a.x != b.x {
    a.x < b.x
  } else {
    a.is_site && !b.is_site
  }
}

pub fn EventQueue::push_site(
  self : EventQueue,
  site_idx : Int,
  x : Double,
  y : Double,
) -> Int {
  let id = self.events.length()
  self.events.push({
    is_site: true,
    y,
    x,
    payload: site_idx,
    cx: x,
    cy: y,
  })
  self.valid.push(true)
  self.push_id(id)
  id
}

pub fn EventQueue::push_circle(
  self : EventQueue,
  arc_idx : Int,
  bottom_y : Double,
  cx : Double,
  cy : Double,
) -> Int {
  let id = self.events.length()
  self.events.push({
    is_site: false,
    y: bottom_y,
    x: cx,
    payload: arc_idx,
    cx,
    cy,
  })
  self.valid.push(true)
  self.push_id(id)
  id
}

pub fn EventQueue::invalidate(self : EventQueue, id : Int) -> Unit {
  if id >= 0 && id < self.valid.length() {
    self.valid[id] = false
  }
}

fn EventQueue::push_id(self : EventQueue, id : Int) -> Unit {
  let mut idx = self.heap.length()
  self.heap.push(id)
  while idx > 0 {
    let parent = (idx - 1) >> 1
    let p_id = self.heap[parent]
    if event_higher_priority(self.events[id], self.events[p_id]) {
      self.heap[idx] = p_id
      idx = parent
    } else {
      break
    }
  }
  self.heap[idx] = id
}

pub fn EventQueue::pop_valid(self : EventQueue) -> (Bool, Int, SweepEvent) {
  let dummy : SweepEvent = {
    is_site: true,
    y: 0.0,
    x: 0.0,
    payload: -1,
    cx: 0.0,
    cy: 0.0,
  }
  while self.heap.length() > 0 {
    let top_id = self.heap[0]
    let last_idx = self.heap.length() - 1
    let last_id = self.heap.pop().unwrap()
    if last_idx > 0 {
      let mut idx = 0
      let half = last_idx >> 1
      while idx < half {
        let left = (idx << 1) + 1
        let right = left + 1
        let mut best = left
        if right < last_idx &&
          event_higher_priority(
            self.events[self.heap[right]],
            self.events[self.heap[left]],
          ) {
          best = right
        }
        let best_id = self.heap[best]
        if event_higher_priority(self.events[best_id], self.events[last_id]) {
          self.heap[idx] = best_id
          idx = best
        } else {
          break
        }
      }
      self.heap[idx] = last_id
    }
    if self.valid[top_id] {
      self.valid[top_id] = false
      return (true, top_id, self.events[top_id])
    }
  }
  (false, -1, dummy)
}

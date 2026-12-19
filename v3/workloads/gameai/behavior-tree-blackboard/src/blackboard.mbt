///|
pub enum BBValue {
  IntVal(Int)
  FloatVal(Double)
  BoolVal(Bool)
  Vec2Val(Double, Double)
}

///|
pub struct Blackboard {
  entries : @hashmap.HashMap[String, BBValue]
  mut writes : Int
}

///|
pub fn Blackboard::new() -> Blackboard {
  { entries: @hashmap.HashMap::from_array([], capacity=64), writes: 0 }
}

///|
pub fn Blackboard::set_int(self : Blackboard, key : String, v : Int) -> Unit {
  self.entries.set(key, IntVal(v))
  self.writes = self.writes + 1
}

///|
pub fn Blackboard::set_float(
  self : Blackboard,
  key : String,
  v : Double,
) -> Unit {
  self.entries.set(key, FloatVal(v))
  self.writes = self.writes + 1
}

///|
pub fn Blackboard::set_bool(self : Blackboard, key : String, v : Bool) -> Unit {
  self.entries.set(key, BoolVal(v))
  self.writes = self.writes + 1
}

///|
pub fn Blackboard::set_vec2(
  self : Blackboard,
  key : String,
  x : Double,
  y : Double,
) -> Unit {
  self.entries.set(key, Vec2Val(x, y))
  self.writes = self.writes + 1
}

///|
pub fn Blackboard::get_int(
  self : Blackboard,
  key : String,
  fallback : Int,
) -> Int {
  match self.entries.get(key) {
    Some(IntVal(v)) => v
    _ => fallback
  }
}

///|
pub fn Blackboard::get_float(
  self : Blackboard,
  key : String,
  fallback : Double,
) -> Double {
  match self.entries.get(key) {
    Some(FloatVal(v)) => v
    _ => fallback
  }
}

///|
pub fn Blackboard::get_bool(
  self : Blackboard,
  key : String,
  fallback : Bool,
) -> Bool {
  match self.entries.get(key) {
    Some(BoolVal(v)) => v
    _ => fallback
  }
}

///|
pub fn Blackboard::get_vec2(
  self : Blackboard,
  key : String,
) -> (Double, Double) {
  match self.entries.get(key) {
    Some(Vec2Val(x, y)) => (x, y)
    _ => (0.0, 0.0)
  }
}

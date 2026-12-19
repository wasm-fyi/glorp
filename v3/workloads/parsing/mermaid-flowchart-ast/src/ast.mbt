///|
pub enum Direction {
  TD
  TB
  LR
  RL
  BT
}

///|
pub enum NodeShape {
  DefaultShape
  Rect
  RoundRect
  Stadium
  Subroutine
  Cylinder
  Circle
  Diamond
  Hexagon
  Parallelogram
}

///|
pub enum EdgeStyle {
  SolidArrow
  OpenLink
  DottedArrow
  DottedLink
  ThickArrow
  ThickLink
  BiArrow
}

///|
pub struct Node {
  idx : Int
  id : String
  mut label : String
  mut shape : NodeShape
  mut subgraph_id : Int
  classes : Array[String]
  out_edges : Array[Edge]
  in_edges : Array[Edge]
}

///|
pub struct Edge {
  src : Node
  dst : Node
  style : EdgeStyle
  label : String
  length_rank : Int
}

///|
pub struct Subgraph {
  id : Int
  name : String
  title : String
  parent_id : Int
  mut direction : Direction?
  node_ids : Array[String]
  children : Array[Int]
}

///|
pub struct ClassDef {
  name : String
  styles : String
}

///|
pub struct Flowchart {
  mut direction : Direction
  nodes : Array[Node]
  node_map : @hashmap.HashMap[String, Node]
  edges : Array[Edge]
  subgraphs : Array[Subgraph]
  class_defs : Array[ClassDef]
}

///|
pub fn Flowchart::new(dir : Direction) -> Flowchart {
  {
    direction: dir,
    nodes: [],
    node_map: @hashmap.HashMap([], capacity=32),
    edges: [],
    subgraphs: [],
    class_defs: [],
  }
}

///|
pub fn Flowchart::ensure_node(
  self : Flowchart,
  id : String,
  active_sg : Int,
) -> Node {
  match self.node_map.get(id) {
    Some(n) => {
      if n.subgraph_id < 0 && active_sg >= 0 {
        n.subgraph_id = active_sg
        self.subgraphs[active_sg].node_ids.push(id)
      }
      n
    }
    None => {
      let n : Node = {
        idx: self.nodes.length(),
        id,
        label: id,
        shape: DefaultShape,
        subgraph_id: active_sg,
        classes: [],
        out_edges: [],
        in_edges: [],
      }
      self.nodes.push(n)
      self.node_map.set(id, n)
      if active_sg >= 0 {
        self.subgraphs[active_sg].node_ids.push(id)
      }
      n
    }
  }
}

///|
pub fn Flowchart::add_edge(
  self : Flowchart,
  src : Node,
  dst : Node,
  style : EdgeStyle,
  label : String,
  length_rank : Int,
) -> Unit {
  let e : Edge = { src, dst, style, label, length_rank }
  self.edges.push(e)
  src.out_edges.push(e)
  dst.in_edges.push(e)
}

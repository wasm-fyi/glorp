///|
/// Cyclic WasmGC object graph model and Kryo reference-preserving class-registry codec.
pub struct ServiceNode {
  uid : Int
  mut name : String
  mut port : Int
  mut weight : Int64
  mut config : ConfigMap?
  edges : Array[EdgeLink]
}

///|
pub struct EdgeLink {
  uid : Int
  mut label : String
  mut latency_delta : Int
  mut target : ServiceNode?
}

///|
pub struct ConfigMap {
  uid : Int
  mut namespace : String
  keys : Array[String]
  vals : Array[Int64]
  mut fallback : ConfigMap?
}

///|
pub enum GraphObj {
  Node(ServiceNode)
  Edge(EdgeLink)
  Cfg(ConfigMap)
}

///|
pub fn GraphObj::uid(self : GraphObj) -> Int {
  match self {
    Node(n) => n.uid
    Edge(e) => e.uid
    Cfg(c) => c.uid
  }
}

///|
pub fn GraphObj::class_id(self : GraphObj) -> Int {
  match self {
    Node(_) => 10
    Edge(_) => 11
    Cfg(_) => 12
  }
}

///|
pub struct KryoEncoder {
  out : KryoOutput
  id_table : @hashmap.HashMap[Int, Int]
  mut next_ref_id : Int
  serializers : @hashmap.HashMap[Int, (KryoEncoder, GraphObj) -> Unit]
  mut backptr_hits : Int
}

///|
pub fn KryoEncoder::new() -> KryoEncoder {
  let enc : KryoEncoder = {
    out: KryoOutput::new(2048),
    id_table: @hashmap.HashMap::new(),
    next_ref_id: 1,
    serializers: @hashmap.HashMap::new(),
    backptr_hits: 0,
  }
  enc.register(10, encode_service_node)
  enc.register(11, encode_edge_link)
  enc.register(12, encode_config_map)
  enc
}

///|
pub fn KryoEncoder::register(
  self : KryoEncoder,
  class_id : Int,
  codec : (KryoEncoder, GraphObj) -> Unit,
) -> Unit {
  self.serializers.set(class_id, codec)
}

///|
/// Reference-preserving object write:
///   0 = NULL
///   1 + varuint(ref_id) = already-seen object backpointer
///   2 + varuint(class_id) + varuint(assigned_ref_id) + payload = new object
pub fn KryoEncoder::write_object_or_null(self : KryoEncoder, obj : GraphObj?) -> Unit {
  match obj {
    None => self.out.write_varuint32(0U)
    Some(o) => {
      let uid = o.uid()
      match self.id_table.get(uid) {
        Some(ref_id) => {
          self.backptr_hits = self.backptr_hits + 1
          self.out.write_varuint32(1U)
          self.out.write_varuint32(ref_id.reinterpret_as_uint())
        }
        None => {
          let ref_id = self.next_ref_id
          self.next_ref_id = self.next_ref_id + 1
          self.id_table.set(uid, ref_id)
          let cid = o.class_id()
          self.out.write_varuint32(2U)
          self.out.write_varuint32(cid.reinterpret_as_uint())
          self.out.write_varuint32(ref_id.reinterpret_as_uint())
          match self.serializers.get(cid) {
            Some(fn_codec) => fn_codec(self, o)
            None => ()
          }
        }
      }
    }
  }
}

///|
fn encode_service_node(enc : KryoEncoder, obj : GraphObj) -> Unit {
  match obj {
    Node(n) => {
      enc.out.write_varint32(n.uid)
      enc.out.write_string(Some(n.name))
      enc.out.write_varint32(n.port)
      enc.out.write_varint64(n.weight)
      let cfg_opt : GraphObj? = match n.config {
        Some(c) => Some(Cfg(c))
        None => None
      }
      enc.write_object_or_null(cfg_opt)
      enc.out.write_varuint32(n.edges.length().reinterpret_as_uint())
      for i = 0; i < n.edges.length(); i = i + 1 {
        enc.write_object_or_null(Some(Edge(n.edges[i])))
      }
    }
    _ => ()
  }
}

///|
fn encode_edge_link(enc : KryoEncoder, obj : GraphObj) -> Unit {
  match obj {
    Edge(e) => {
      enc.out.write_varint32(e.uid)
      enc.out.write_string(Some(e.label))
      enc.out.write_varint32(e.latency_delta)
      let tgt_opt : GraphObj? = match e.target {
        Some(t) => Some(Node(t))
        None => None
      }
      enc.write_object_or_null(tgt_opt)
    }
    _ => ()
  }
}

///|
fn encode_config_map(enc : KryoEncoder, obj : GraphObj) -> Unit {
  match obj {
    Cfg(c) => {
      enc.out.write_varint32(c.uid)
      enc.out.write_string(Some(c.namespace))
      enc.out.write_varuint32(c.keys.length().reinterpret_as_uint())
      for i = 0; i < c.keys.length(); i = i + 1 {
        enc.out.write_string(Some(c.keys[i]))
        enc.out.write_varint64(c.vals[i])
      }
      let fb_opt : GraphObj? = match c.fallback {
        Some(fb) => Some(Cfg(fb))
        None => None
      }
      enc.write_object_or_null(fb_opt)
    }
    _ => ()
  }
}

///|
pub struct KryoDecoder {
  inp : KryoInput
  ref_table : @hashmap.HashMap[Int, GraphObj]
  deserializers : @hashmap.HashMap[Int, (KryoDecoder, Int) -> GraphObj?]
}

///|
pub fn KryoDecoder::new(data : Bytes) -> KryoDecoder {
  let dec : KryoDecoder = {
    inp: KryoInput::new(data),
    ref_table: @hashmap.HashMap::new(),
    deserializers: @hashmap.HashMap::new(),
  }
  dec.register(10, decode_service_node)
  dec.register(11, decode_edge_link)
  dec.register(12, decode_config_map)
  dec
}

///|
pub fn KryoDecoder::register(
  self : KryoDecoder,
  class_id : Int,
  codec : (KryoDecoder, Int) -> GraphObj?,
) -> Unit {
  self.deserializers.set(class_id, codec)
}

///|
pub fn KryoDecoder::read_object_or_null(self : KryoDecoder) -> GraphObj? {
  let tag = self.inp.read_varuint32()
  if tag == 0U {
    return None
  }
  if tag == 1U {
    let ref_id = self.inp.read_varuint32().reinterpret_as_int()
    return self.ref_table.get(ref_id)
  }
  if tag == 2U {
    let cid = self.inp.read_varuint32().reinterpret_as_int()
    let ref_id = self.inp.read_varuint32().reinterpret_as_int()
    match self.deserializers.get(cid) {
      Some(fn_codec) => return fn_codec(self, ref_id)
      None => return None
    }
  }
  None
}

///|
fn decode_service_node(dec : KryoDecoder, ref_id : Int) -> GraphObj? {
  let uid = dec.inp.read_varint32()
  let stub : ServiceNode = { uid, name: "", port: 0, weight: 0L, config: None, edges: [] }
  let g = Node(stub)
  // Pre-register placeholder BEFORE recursing so cycles resolve backpointers cleanly
  dec.ref_table.set(ref_id, g)

  stub.name = match dec.inp.read_string() {
    Some(s) => s
    None => ""
  }
  stub.port = dec.inp.read_varint32()
  stub.weight = dec.inp.read_varint64()
  stub.config = match dec.read_object_or_null() {
    Some(Cfg(c)) => Some(c)
    _ => None
  }
  let edge_count = dec.inp.read_varuint32().reinterpret_as_int()
  for i = 0; i < edge_count; i = i + 1 {
    match dec.read_object_or_null() {
      Some(Edge(e)) => stub.edges.push(e)
      _ => ()
    }
  }
  Some(g)
}

///|
fn decode_edge_link(dec : KryoDecoder, ref_id : Int) -> GraphObj? {
  let uid = dec.inp.read_varint32()
  let stub : EdgeLink = { uid, label: "", latency_delta: 0, target: None }
  let g = Edge(stub)
  dec.ref_table.set(ref_id, g)

  stub.label = match dec.inp.read_string() {
    Some(s) => s
    None => ""
  }
  stub.latency_delta = dec.inp.read_varint32()
  stub.target = match dec.read_object_or_null() {
    Some(Node(t)) => Some(t)
    _ => None
  }
  Some(g)
}

///|
fn decode_config_map(dec : KryoDecoder, ref_id : Int) -> GraphObj? {
  let uid = dec.inp.read_varint32()
  let stub : ConfigMap = { uid, namespace: "", keys: [], vals: [], fallback: None }
  let g = Cfg(stub)
  dec.ref_table.set(ref_id, g)

  stub.namespace = match dec.inp.read_string() {
    Some(s) => s
    None => ""
  }
  let kv_len = dec.inp.read_varuint32().reinterpret_as_int()
  for i = 0; i < kv_len; i = i + 1 {
    let k = match dec.inp.read_string() {
      Some(s) => s
      None => ""
    }
    let v = dec.inp.read_varint64()
    stub.keys.push(k)
    stub.vals.push(v)
  }
  stub.fallback = match dec.read_object_or_null() {
    Some(Cfg(fb)) => Some(fb)
    _ => None
  }
  Some(g)
}

///| Linear Wengert tape arena for reverse-mode automatic differentiation.

pub const OP_LEAF : Int = 0
pub const OP_ADD : Int = 1
pub const OP_SUB : Int = 2
pub const OP_MUL : Int = 3
pub const OP_DIV : Int = 4
pub const OP_NEG : Int = 5
pub const OP_SIN : Int = 6
pub const OP_COS : Int = 7
pub const OP_EXP : Int = 8
pub const OP_LN : Int = 9
pub const OP_SQRT : Int = 10
pub const OP_TANH : Int = 11
pub const OP_SIGMOID : Int = 12
pub const OP_SQR : Int = 13

pub struct Tape {
  op : Array[Int]
  arg1 : Array[Int]
  arg2 : Array[Int]
  val : Array[Double]
  adj : Array[Double]
}

pub fn Tape::new() -> Tape {
  { op: [], arg1: [], arg2: [], val: [], adj: [] }
}

pub fn Tape::clear(self : Tape) -> Unit {
  self.op.clear()
  self.arg1.clear()
  self.arg2.clear()
  self.val.clear()
  self.adj.clear()
}

pub fn Tape::len(self : Tape) -> Int {
  self.op.length()
}

fn Tape::push_node(
  self : Tape,
  opcode : Int,
  a1 : Int,
  a2 : Int,
  v : Double,
) -> Int {
  let id = self.op.length()
  self.op.push(opcode)
  self.arg1.push(a1)
  self.arg2.push(a2)
  self.val.push(v)
  self.adj.push(0.0)
  id
}

pub fn Tape::leaf(self : Tape, v : Double) -> Int {
  self.push_node(OP_LEAF, -1, -1, v)
}

pub fn Tape::add(self : Tape, a : Int, b : Int) -> Int {
  self.push_node(OP_ADD, a, b, self.val[a] + self.val[b])
}

pub fn Tape::sub(self : Tape, a : Int, b : Int) -> Int {
  self.push_node(OP_SUB, a, b, self.val[a] - self.val[b])
}

pub fn Tape::mul(self : Tape, a : Int, b : Int) -> Int {
  self.push_node(OP_MUL, a, b, self.val[a] * self.val[b])
}

pub fn Tape::div(self : Tape, a : Int, b : Int) -> Int {
  self.push_node(OP_DIV, a, b, self.val[a] / self.val[b])
}

pub fn Tape::neg(self : Tape, a : Int) -> Int {
  self.push_node(OP_NEG, a, -1, -self.val[a])
}

pub fn Tape::sin(self : Tape, a : Int) -> Int {
  self.push_node(OP_SIN, a, -1, @math.sin(self.val[a]))
}

pub fn Tape::cos(self : Tape, a : Int) -> Int {
  self.push_node(OP_COS, a, -1, @math.cos(self.val[a]))
}

pub fn Tape::exp(self : Tape, a : Int) -> Int {
  self.push_node(OP_EXP, a, -1, @math.exp(self.val[a]))
}

pub fn Tape::ln(self : Tape, a : Int) -> Int {
  self.push_node(OP_LN, a, -1, @math.ln(self.val[a]))
}

pub fn Tape::sqrt(self : Tape, a : Int) -> Int {
  self.push_node(OP_SQRT, a, -1, self.val[a].sqrt())
}

pub fn Tape::tanh(self : Tape, a : Int) -> Int {
  let x = self.val[a]
  let t = if x > 20.0 {
    1.0
  } else if x < -20.0 {
    -1.0
  } else {
    let e2 = @math.exp(2.0 * x)
    (e2 - 1.0) / (e2 + 1.0)
  }
  self.push_node(OP_TANH, a, -1, t)
}

pub fn Tape::sigmoid(self : Tape, a : Int) -> Int {
  let x = self.val[a]
  let s = if x >= 0.0 {
    1.0 / (1.0 + @math.exp(-x))
  } else {
    let ex = @math.exp(x)
    ex / (1.0 + ex)
  }
  self.push_node(OP_SIGMOID, a, -1, s)
}

pub fn Tape::sqr(self : Tape, a : Int) -> Int {
  let v = self.val[a]
  self.push_node(OP_SQR, a, -1, v * v)
}

///| Single reverse-pass adjoint backpropagation from root scalar node down to 0.
pub fn Tape::backward(self : Tape, root : Int) -> Unit {
  for i = 0; i <= root; i = i + 1 {
    self.adj[i] = 0.0
  }
  self.adj[root] = 1.0

  let mut i = root
  while i >= 0 {
    let g = self.adj[i]
    if g != 0.0 {
      let code = self.op[i]
      let a = self.arg1[i]
      let b = self.arg2[i]
      if code == OP_ADD {
        self.adj[a] = self.adj[a] + g
        self.adj[b] = self.adj[b] + g
      } else if code == OP_SUB {
        self.adj[a] = self.adj[a] + g
        self.adj[b] = self.adj[b] - g
      } else if code == OP_MUL {
        self.adj[a] = self.adj[a] + g * self.val[b]
        self.adj[b] = self.adj[b] + g * self.val[a]
      } else if code == OP_DIV {
        let vb = self.val[b]
        self.adj[a] = self.adj[a] + g / vb
        self.adj[b] = self.adj[b] - g * (self.val[a] / (vb * vb))
      } else if code == OP_NEG {
        self.adj[a] = self.adj[a] - g
      } else if code == OP_SIN {
        self.adj[a] = self.adj[a] + g * @math.cos(self.val[a])
      } else if code == OP_COS {
        self.adj[a] = self.adj[a] - g * @math.sin(self.val[a])
      } else if code == OP_EXP {
        self.adj[a] = self.adj[a] + g * self.val[i]
      } else if code == OP_LN {
        self.adj[a] = self.adj[a] + g / self.val[a]
      } else if code == OP_SQRT {
        self.adj[a] = self.adj[a] + g / (2.0 * self.val[i])
      } else if code == OP_TANH {
        let y = self.val[i]
        self.adj[a] = self.adj[a] + g * (1.0 - y * y)
      } else if code == OP_SIGMOID {
        let y = self.val[i]
        self.adj[a] = self.adj[a] + g * y * (1.0 - y)
      } else if code == OP_SQR {
        self.adj[a] = self.adj[a] + g * (2.0 * self.val[a])
      }
    }
    i = i - 1
  }
}

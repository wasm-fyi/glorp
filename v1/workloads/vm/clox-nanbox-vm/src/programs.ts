// Real Lox benchmark programs exercising NaN-boxing, closures, upvalues, OOP inheritance, super, string interning, and mark-sweep GC

export const LOX_CLOSURES_UPVALUES: string = `
fun makeCounter(start, step) {
  var val = start;
  fun inc() {
    val = val + step;
    return val;
  }
  fun dec() {
    val = val - 1;
    return val;
  }
  fun dispatch(op) {
    if (op == 1) return inc();
    if (op == 2) return dec();
    return val;
  }
  return dispatch;
}

fun compose(f, g) {
  fun applied(x) {
    return f(g(x));
  }
  return applied;
}

var fns = nil;
fun pair(a, b) {
  fun get(which) {
    if (which == 0) return a;
    return b;
  }
  return get;
}

var acc = 0;
for (var i = 1; i <= 12; i = i + 1) {
  var c = makeCounter(i * 10, i);
  acc = acc + c(1) + c(1) + c(2);
  fns = pair(c, fns);
}

var cur = fns;
while (cur != nil) {
  var fn = cur(0);
  acc = acc + fn(0);
  cur = cur(1);
}

fun add3(x) { return x + 3; }
fun mul5(x) { return x * 5; }
var h = compose(add3, mul5);
acc = acc + h(17);

print acc;
`;

export const LOX_OOP_INHERITANCE: string = `
class Vec2 {
  init(x, y) {
    this.x = x;
    this.y = y;
  }
  dot(other) {
    return this.x * other.x + this.y * other.y;
  }
  norm2() {
    return this.x * this.x + this.y * this.y;
  }
  scale(k) {
    return Vec2(this.x * k, this.y * k);
  }
}

class WeightedVec2 < Vec2 {
  init(x, y, w) {
    super.init(x, y);
    this.w = w;
  }
  norm2() {
    return super.norm2() * this.w;
  }
  mix(other) {
    var d = super.dot(other);
    return d + this.w;
  }
}

var sum = 0;
for (var i = 1; i <= 25; i = i + 1) {
  var a = WeightedVec2(i, i + 2, 3);
  var b = Vec2(i + 1, i + 3);
  var s = b.scale(2);
  sum = sum + a.norm2() + a.mix(s);
  var boundNorm = a.norm2;
  sum = sum + boundNorm();
}
print sum;
`;

export const LOX_GC_TREES_AND_STRINGS: string = `
class Tree {
  init(item, depth) {
    this.item = item;
    this.depth = depth;
    if (depth > 0) {
      var item2 = item * 2;
      depth = depth - 1;
      this.left = Tree(item2 - 1, depth);
      this.right = Tree(item2, depth);
    } else {
      this.left = nil;
      this.right = nil;
    }
  }
  check() {
    if (this.left == nil) {
      return this.item;
    }
    return this.item + this.left.check() - this.right.check();
  }
}

var longLived = Tree(1, 5);
var total = 0;
var strAcc = "glorp";
for (var d = 2; d <= 5; d = d + 1) {
  for (var iter = 1; iter <= 6; iter = iter + 1) {
    var t1 = Tree(iter, d);
    var t2 = Tree(-iter, d);
    total = total + t1.check() + t2.check();
  }
  var tag = "epoch_" + "x";
  if (tag == "epoch_x") {
    total = total + 7;
  }
}
total = total + longLived.check();
if (strAcc + "_vm" == "glorp_vm") {
  total = total + 100;
}
print total;
`;

export const LOX_FIB_AND_ZOO: string = `
fun fib(n) {
  if (n < 2) return n;
  return fib(n - 2) + fib(n - 1);
}

class Zoo {
  init() {
    this.aardvark = 1;
    this.baboon = 1;
    this.cat = 1;
    this.donkey = 1;
    this.elephant = 1;
    this.fox = 1;
  }
  ant() { return this.aardvark; }
  banana() { return this.baboon; }
  tuna() { return this.cat; }
  hay() { return this.donkey; }
  grass() { return this.elephant; }
  mouse() { return this.fox; }
}

var zoo = Zoo();
var sum = 0;
for (var i = 0; i < 80; i = i + 1) {
  sum = sum + zoo.ant() + zoo.banana() + zoo.tuna() + zoo.hay() + zoo.grass() + zoo.mouse();
}
var f16 = fib(16);
print sum + f16;
`;

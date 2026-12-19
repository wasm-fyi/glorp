// Real JavaScript workload suite compiled from source -> atom-interned bytecode -> WasmGC + exceptions.

// 1. Hidden-class shape transitions, inline caches, prototype-like property mutations, & shape metadata
export const PROG_SHAPES_IC: string = `
function makePoint(x, y, z) {
  let p = { x: x, y: y };
  p.z = z;
  p.norm = x * x + y * y + z * z;
  return p;
}
function sumPoints(n) {
  let acc = 0;
  let i = 0;
  while (i < n) {
    let a = makePoint(i + 1, (i * 3) % 97, (i ^ 7) + 2);
    let b = { y: i + 5, x: i + 2 };
    b.z = i * 2 + 1;
    b.tag = "pt";
    acc = acc + a.x + a.y + a.z + a.norm + b.x + b.y + b.z + b.tag + a.__shapeMeta() + b.__shapeMeta();
    i++;
  }
  return acc;
}
return sumPoints(90);
`;

// 2. Deep multi-frame Wasm exceptions unwinding (try/catch + nested calls + div0 + user throw)
export const PROG_EXCEPTIONS_UNWIND: string = `
function checkLevel(depth, val) {
  if (depth <= 0) {
    if ((val % 5) == 0) {
      throw val * 17 + 9;
    }
    return val / (val % 3);
  }
  return checkLevel(depth - 1, val + depth * 3) + 11;
}
let total = 0;
for (let k = 1; k <= 40; k++) {
  try {
    let r = checkLevel(4, k);
    total += r * 3;
  } catch (err) {
    total += err ^ 1337;
  }
}
return total;
`;

// 3. Closures with captured upvalues, extensible WasmGC arrays (.push/.pop), and quicksort
export const PROG_CLOSURES_ARRAY_SORT: string = `
function makeCounter(seed, step) {
  let cur = seed;
  return function(delta) {
    cur = cur + step + delta;
    return cur;
  };
}
let c1 = makeCounter(13, 7);
let c2 = makeCounter(101, 11);
let arr = [];
for (let i = 0; i < 64; i++) {
  let v = (c1(i) ^ c2(i * 2)) % 997;
  arr.push(v);
}
function qsort(a, lo, hi) {
  if (lo < hi) {
    let pivot = a[hi];
    let p = lo;
    for (let j = lo; j < hi; j++) {
      if (a[j] <= pivot) {
        let tmp = a[p];
        a[p] = a[j];
        a[j] = tmp;
        p++;
      }
    }
    let tmp2 = a[p];
    a[p] = a[hi];
    a[hi] = tmp2;
    qsort(a, lo, p - 1);
    qsort(a, p + 1, hi);
  }
  return 0;
}
qsort(arr, 0, arr.length - 1);
let hash = 0;
let idx = 0;
while (arr.length > 0) {
  let x = arr.pop();
  hash = (hash * 33 + x + idx) & 2147483647;
  idx++;
}
return hash + arr.__shapeMeta();
`;

// 4. Binary search tree & linked-node GC workload with atom-interned field access
export const PROG_BST_NODES: string = `
function newNode(key, val) {
  return { key: key, val: val, left: 0, right: 0 };
}
function insertNode(root, key, val) {
  if (root == 0) {
    return newNode(key, val);
  }
  if (key < root.key) {
    root.left = insertNode(root.left, key, val);
  } else {
    root.right = insertNode(root.right, key, val);
  }
  return root;
}
function sumTree(node, depth) {
  if (node == 0) {
    return 0;
  }
  return node.val * (depth + 1) + sumTree(node.left, depth + 1) + sumTree(node.right, depth + 1);
}
let tree = 0;
let rng = 12345;
for (let i = 0; i < 48; i++) {
  rng = (rng * 1103515245 + 12345) & 65535;
  tree = insertNode(tree, rng % 500, i * 19 + 3);
}
return sumTree(tree, 0);
`;

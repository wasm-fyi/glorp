// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
const label = new StaticArray<i32>(9600);
const size = new StaticArray<i32>(9600);
const mins = new StaticArray<i32>(9600);
const maxs = new StaticArray<i32>(9600);
function root(x: i32): i32 {
  let node = x;
  while (label[node] != node) {
    label[node] = label[label[node]];
    node = label[node];
  }
  return node;
}
function merge(first: i32, second: i32): i32 {
  let a = root(first);
  let b = root(second);
  if (a != b) {
    if (size[b] > size[a] || (size[b] == size[a] && b < a)) {
      let temp = a;
      a = b;
      b = temp;
    }
    label[b] = a;
    size[a] = size[a] + size[b];
    if (mins[b] < mins[a]) {
      mins[a] = mins[b];
    }
    if (maxs[b] > maxs[a]) {
      maxs[a] = maxs[b];
    }
  }
  return 0;
}
function land(p: i32, season: i32): i32 {
  let x = p % 120;
  let y = p / 120;
  return (((x / 9) * (y / 7) * 5 + (x * 79 + y * 43 + season * 37) % 53) % 37) / 17;
}
export function benchmark(): i32 {
  let digest = 17;
  let season = 0;
  while (season < 30) {
    let p = 0;
    while (p < 9600) {
      label[p] = p;
      size[p] = 1;
      mins[p] = p;
      maxs[p] = p;
      p = p + 1;
    }
    p = 0;
    while (p < 9600) {
      let h = land(p, season);
      if (h != 0) {
        if (p % 120 != 0 && land(p - 1, season) == h) {
          merge(p, p - 1);
        }
        if (p >= 120 && land(p - 120, season) == h) {
          merge(p, p - 120);
        }
      }
      p = p + 1;
    }
    p = 0;
    while (p < 9600) {
      if (land(p, season) != 0) {
        let r = root(p);
        if (p == mins[r]) {
          digest = mix(digest, p);
          digest = mix(digest, size[r]);
          digest = mix(digest, maxs[r]);
        }
      }
      p = p + 1;
    }
    season = season + 1;
  }
  return digest;
}

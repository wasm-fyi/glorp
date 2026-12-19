export const MAP_W: i32 = 32;
export const MAP_H: i32 = 32;
export const NUM_WAYPOINTS: i32 = 24;
export const NUM_SECTORS: i32 = 24;

// Tile codes: 0 = floor, 1 = solid wall, 2 = shadow cover floor
const GRID_PTR: usize = memory.data(MAP_W * MAP_H);

// Waypoint coordinates and graph routing tables
const WP_X_PTR: usize = memory.data(NUM_WAYPOINTS * 4);
const WP_Y_PTR: usize = memory.data(NUM_WAYPOINTS * 4);
const WP_NEXT_PTR: usize = memory.data(NUM_WAYPOINTS * NUM_WAYPOINTS * 4);
const WP_DIST_PTR: usize = memory.data(NUM_WAYPOINTS * NUM_WAYPOINTS * 4);

// Search sectors (center x, y, cleared_until_tick, claimed_by)
const SEC_X_PTR: usize = memory.data(NUM_SECTORS * 4);
const SEC_Y_PTR: usize = memory.data(NUM_SECTORS * 4);
const SEC_CLEARED_PTR: usize = memory.data(NUM_SECTORS * 4);
const SEC_CLAIMED_PTR: usize = memory.data(NUM_SECTORS * 4);

@inline
export function setTile(x: i32, y: i32, v: u8): void {
  if (x >= 0 && x < MAP_W && y >= 0 && y < MAP_H) {
    store<u8>(GRID_PTR + <usize>(y * MAP_W + x), v);
  }
}

@inline
export function getTile(x: i32, y: i32): u8 {
  if (x < 0 || x >= MAP_W || y < 0 || y >= MAP_H) return 1;
  return load<u8>(GRID_PTR + <usize>(y * MAP_W + x));
}

@inline
export function isWallAt(x: f32, y: f32): bool {
  return getTile(<i32>Mathf.floor(x), <i32>Mathf.floor(y)) == 1;
}

@inline
export function isShadowAt(x: f32, y: f32): bool {
  return getTile(<i32>Mathf.floor(x), <i32>Mathf.floor(y)) == 2;
}

function addWallRect(x0: i32, y0: i32, x1: i32, y1: i32): void {
  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      setTile(x, y, 1);
    }
  }
}

function addShadowRect(x0: i32, y0: i32, x1: i32, y1: i32): void {
  for (let y = y0; y <= y1; y++) {
    for (let x = x0; x <= x1; x++) {
      if (getTile(x, y) == 0) setTile(x, y, 2);
    }
  }
}

// Builds stealth facility floorplan, patrol waypoint graph, Floyd-Warshall all-pairs
// shortest paths, and search-sector grid.
export function initFacilityMap(variant: i32): void {
  // Clear floor
  for (let i = 0; i < MAP_W * MAP_H; i++) {
    store<u8>(GRID_PTR + <usize>i, 0);
  }

  // Outer perimeter walls
  addWallRect(0, 0, MAP_W - 1, 0);
  addWallRect(0, MAP_H - 1, MAP_W - 1, MAP_H - 1);
  addWallRect(0, 0, 0, MAP_H - 1);
  addWallRect(MAP_W - 1, 0, MAP_W - 1, MAP_H - 1);

  // Interior walls with doorways & pillars
  addWallRect(10, 1, 10, 12);
  setTile(10, 5, 0);
  setTile(10, 6, 0);
  addWallRect(10, 16, 10, 30);
  setTile(10, 22, 0);
  setTile(10, 23, 0);

  addWallRect(21, 1, 21, 14);
  setTile(21, 8, 0);
  setTile(21, 9, 0);
  addWallRect(21, 18, 21, 30);
  setTile(21, 25, 0);

  addWallRect(1, 15, 7, 15);
  addWallRect(13, 15, 18, 15);
  addWallRect(24, 15, 30, 15);

  // Pillars & crate cover
  addWallRect(5, 5, 6, 6);
  addWallRect(15, 6, 16, 8);
  addWallRect(25, 5, 27, 6);
  addWallRect(4, 23, 5, 25);
  addWallRect(15, 22, 16, 24);
  addWallRect(25, 22, 26, 23);

  if (variant != 0) {
    addWallRect(14, 11, 17, 12);
    addWallRect(25, 11, 27, 11);
  }

  // Shadow alcoves
  addShadowRect(2, 2, 4, 4);
  addShadowRect(7, 8, 9, 11);
  addShadowRect(12, 2, 14, 4);
  addShadowRect(18, 10, 20, 13);
  addShadowRect(23, 2, 25, 4);
  addShadowRect(2, 18, 4, 21);
  addShadowRect(12, 18, 14, 21);
  addShadowRect(27, 18, 29, 21);
  addShadowRect(18, 26, 20, 29);

  // 24 patrol waypoints spanning corridors and rooms
  const wpx: StaticArray<f32> = [
    2.5, 8.0, 2.5, 8.0, 5.5, 8.5,
    12.5, 19.0, 12.5, 19.0, 15.5, 12.5,
    23.5, 29.0, 23.5, 29.0, 26.5, 23.5,
    5.5, 15.5, 26.5, 19.5, 11.5, 20.5
  ];
  const wpy: StaticArray<f32> = [
    2.5, 5.5, 12.5, 19.5, 28.0, 22.5,
    5.5, 3.5, 13.5, 19.5, 28.0, 22.5,
    3.5, 8.5, 13.5, 19.5, 28.0, 25.5,
    11.5, 13.5, 11.5, 16.5, 16.5, 8.5
  ];

  for (let i = 0; i < NUM_WAYPOINTS; i++) {
    store<f32>(WP_X_PTR + <usize>(i << 2), unchecked(wpx[i]));
    store<f32>(WP_Y_PTR + <usize>(i << 2), unchecked(wpy[i]));
    store<f32>(SEC_X_PTR + <usize>(i << 2), unchecked(wpx[i]));
    store<f32>(SEC_Y_PTR + <usize>(i << 2), unchecked(wpy[i]));
    store<i32>(SEC_CLEARED_PTR + <usize>(i << 2), -1000);
    store<i32>(SEC_CLAIMED_PTR + <usize>(i << 2), -1);
  }

  // Initialize Floyd-Warshall distance and next-hop matrices using line-of-sight edges
  for (let i = 0; i < NUM_WAYPOINTS; i++) {
    const xi = load<f32>(WP_X_PTR + <usize>(i << 2));
    const yi = load<f32>(WP_Y_PTR + <usize>(i << 2));
    for (let j = 0; j < NUM_WAYPOINTS; j++) {
      const idx = <usize>((i * NUM_WAYPOINTS + j) << 2);
      if (i == j) {
        store<f32>(WP_DIST_PTR + idx, 0.0);
        store<i32>(WP_NEXT_PTR + idx, j);
      } else {
        const xj = load<f32>(WP_X_PTR + <usize>(j << 2));
        const yj = load<f32>(WP_Y_PTR + <usize>(j << 2));
        const dx = xj - xi;
        const dy = yj - yi;
        const dist = Mathf.sqrt(dx * dx + dy * dy);
        if (dist <= 13.5 && hasLineOfSight(xi, yi, xj, yj)) {
          store<f32>(WP_DIST_PTR + idx, dist);
          store<i32>(WP_NEXT_PTR + idx, j);
        } else {
          store<f32>(WP_DIST_PTR + idx, 1e6);
          store<i32>(WP_NEXT_PTR + idx, -1);
        }
      }
    }
  }

  // Floyd-Warshall all-pairs shortest path
  for (let k = 0; k < NUM_WAYPOINTS; k++) {
    for (let i = 0; i < NUM_WAYPOINTS; i++) {
      const dik = load<f32>(WP_DIST_PTR + <usize>((i * NUM_WAYPOINTS + k) << 2));
      if (dik >= 1e5) continue;
      for (let j = 0; j < NUM_WAYPOINTS; j++) {
        const dkj = load<f32>(WP_DIST_PTR + <usize>((k * NUM_WAYPOINTS + j) << 2));
        const alt = dik + dkj;
        const ij = <usize>((i * NUM_WAYPOINTS + j) << 2);
        if (alt < load<f32>(WP_DIST_PTR + ij)) {
          store<f32>(WP_DIST_PTR + ij, alt);
          store<i32>(WP_NEXT_PTR + ij, load<i32>(WP_NEXT_PTR + <usize>((i * NUM_WAYPOINTS + k) << 2)));
        }
      }
    }
  }
}

export function getWpX(i: i32): f32 {
  return load<f32>(WP_X_PTR + <usize>(i << 2));
}

export function getWpY(i: i32): f32 {
  return load<f32>(WP_Y_PTR + <usize>(i << 2));
}

export function getNextHop(fromWp: i32, toWp: i32): i32 {
  const nh = load<i32>(WP_NEXT_PTR + <usize>((fromWp * NUM_WAYPOINTS + toWp) << 2));
  return nh >= 0 ? nh : toWp;
}

export function nearestWaypoint(x: f32, y: f32): i32 {
  let best = 0;
  let bestD2: f32 = 1e9;
  for (let i = 0; i < NUM_WAYPOINTS; i++) {
    const dx = getWpX(i) - x;
    const dy = getWpY(i) - y;
    const d2 = dx * dx + dy * dy;
    if (d2 < bestD2) {
      bestD2 = d2;
      best = i;
    }
  }
  return best;
}

export function getSectorX(s: i32): f32 {
  return load<f32>(SEC_X_PTR + <usize>(s << 2));
}

export function getSectorY(s: i32): f32 {
  return load<f32>(SEC_Y_PTR + <usize>(s << 2));
}

export function getSectorCleared(s: i32): i32 {
  return load<i32>(SEC_CLEARED_PTR + <usize>(s << 2));
}

export function setSectorCleared(s: i32, tick: i32): void {
  store<i32>(SEC_CLEARED_PTR + <usize>(s << 2), tick);
}

export function getSectorClaimed(s: i32): i32 {
  return load<i32>(SEC_CLAIMED_PTR + <usize>(s << 2));
}

export function setSectorClaimed(s: i32, guardId: i32): void {
  store<i32>(SEC_CLAIMED_PTR + <usize>(s << 2), guardId);
}

// Raycast line-of-sight check using uniform stepping
export function hasLineOfSight(x0: f32, y0: f32, x1: f32, y1: f32): bool {
  const dx = x1 - x0;
  const dy = y1 - y0;
  const dist = Mathf.sqrt(dx * dx + dy * dy);
  const steps = <i32>Mathf.ceil(dist * 3.0);
  if (steps <= 0) return true;
  const inv: f32 = <f32>1.0 / <f32>steps;
  for (let s: i32 = 1; s < steps; s++) {
    const t: f32 = <f32>s * inv;
    if (isWallAt(x0 + dx * t, y0 + dy * t)) return false;
  }
  return true;
}

// Counts wall crossings for acoustic sound attenuation through walls
export function countWallThickness(x0: f32, y0: f32, x1: f32, y1: f32): i32 {
  const dx = x1 - x0;
  const dy = y1 - y0;
  const dist = Mathf.sqrt(dx * dx + dy * dy);
  const steps = <i32>Mathf.ceil(dist * 2.0);
  if (steps <= 0) return 0;
  const inv: f32 = <f32>1.0 / <f32>steps;
  let hits: i32 = 0;
  for (let s: i32 = 1; s < steps; s++) {
    const t: f32 = <f32>s * inv;
    if (isWallAt(x0 + dx * t, y0 + dy * t)) hits++;
  }
  return hits;
}

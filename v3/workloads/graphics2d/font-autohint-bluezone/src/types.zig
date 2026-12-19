pub const MAX_PTS: usize = 96;
pub const MAX_CONTOURS: usize = 6;
pub const MAX_SEGS: usize = 48;
pub const MAX_EDGES: usize = 32;
pub const NUM_BLUES: usize = 6;

pub const BlueKind = enum(u8) {
    cap_top = 0,
    x_top = 1,
    base_flat = 2,
    desc_bot = 3,
    asc_top = 4,
    fig_top = 5,
};

pub const Dir = enum(u8) {
    none = 0,
    right = 1, // +X (horizontal)
    left = 2,  // -X (horizontal)
    up = 3,    // +Y (vertical)
    down = 4,  // -Y (vertical)
};

pub const GlyphPoint = struct {
    ox: f32,
    oy: f32,
    fx: f32,
    fy: f32,
    on_curve: bool,
    touched_x: bool,
    touched_y: bool,
};

pub const GlyphOutline = struct {
    codepoint: u8,
    pts: [MAX_PTS]GlyphPoint,
    n_pts: usize,
    contour_ends: [MAX_CONTOURS]usize,
    n_contours: usize,
};

pub const Segment = struct {
    dir: Dir,
    pos: f32,       // constant coordinate (y for horiz, x for vert)
    min_coord: f32, // span start
    max_coord: f32, // span end
    first_pt: usize,
    last_pt: usize,
    is_round: bool,
    link_idx: i16,
    serif_idx: i16,
    edge_idx: i16,
    score: f32,
};

pub const AxisEdge = struct {
    fpos: f32,      // original font coordinate
    opos: f32,      // scaled un-fitted pixel coordinate (26.6-like float)
    pos: f32,       // grid-fitted pixel coordinate
    scale: f32,
    is_round: bool,
    is_serif: bool,
    blue_idx: i8,   // -1 if not snapped to blue zone
    link_idx: i16,
    serif_idx: i16,
    seg_start: usize,
    seg_count: usize,
    seg_indices: [8]usize,
};

pub const BlueZone = struct {
    ref_pos: f32,
    shoot_pos: f32,
    ref_fit: f32,
    shoot_fit: f32,
    is_top: bool,
    active: bool,
};

pub const LatinMetrics = struct {
    upem: f32,
    std_width_h: f32,
    std_width_v: f32,
    blues: [NUM_BLUES]BlueZone,
};

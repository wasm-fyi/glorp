use prost::Message;

/// Mapbox Vector Tile v2.1 protobuf schema (`vector_tile.proto`)
#[derive(Clone, PartialEq, Message)]
pub struct Tile {
    #[prost(message, repeated, tag = "3")]
    pub layers: Vec<Layer>,
}

#[derive(Clone, PartialEq, Message)]
pub struct Layer {
    #[prost(string, tag = "1")]
    pub name: String,
    #[prost(message, repeated, tag = "2")]
    pub features: Vec<Feature>,
    #[prost(string, repeated, tag = "3")]
    pub keys: Vec<String>,
    #[prost(message, repeated, tag = "4")]
    pub values: Vec<Value>,
    #[prost(uint32, optional, tag = "5")]
    pub extent: Option<u32>,
    #[prost(uint32, tag = "15")]
    pub version: u32,
}

#[derive(Clone, PartialEq, Message)]
pub struct Feature {
    #[prost(uint64, optional, tag = "1")]
    pub id: Option<u64>,
    #[prost(uint32, repeated, tag = "2")]
    pub tags: Vec<u32>,
    #[prost(enumeration = "GeomType", optional, tag = "3")]
    pub geom_type: Option<i32>,
    #[prost(uint32, repeated, tag = "4")]
    pub geometry: Vec<u32>,
}

#[derive(Clone, PartialEq, Message)]
pub struct Value {
    #[prost(string, optional, tag = "1")]
    pub string_value: Option<String>,
    #[prost(float, optional, tag = "2")]
    pub float_value: Option<f32>,
    #[prost(double, optional, tag = "3")]
    pub double_value: Option<f64>,
    #[prost(int64, optional, tag = "4")]
    pub int_value: Option<i64>,
    #[prost(uint64, optional, tag = "5")]
    pub uint_value: Option<u64>,
    #[prost(sint64, optional, tag = "6")]
    pub sint_value: Option<i64>,
    #[prost(bool, optional, tag = "7")]
    pub bool_value: Option<bool>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, prost::Enumeration)]
#[repr(i32)]
pub enum GeomType {
    Unknown = 0,
    Point = 1,
    LineString = 2,
    Polygon = 3,
}

#[inline]
pub fn zigzag_encode(n: i32) -> u32 {
    ((n << 1) ^ (n >> 31)) as u32
}

#[inline]
pub fn zigzag_decode(n: u32) -> i32 {
    ((n >> 1) as i32) ^ (-((n & 1) as i32))
}

#[inline]
pub fn cmd_integer(cmd_id: u32, count: u32) -> u32 {
    (cmd_id & 0x7) | (count << 3)
}

pub fn encode_points(pts: &[(i32, i32)]) -> Vec<u32> {
    let mut out = Vec::with_capacity(1 + pts.len() * 2);
    out.push(cmd_integer(1, pts.len() as u32));
    let mut cx = 0i32;
    let mut cy = 0i32;
    for &(px, py) in pts {
        out.push(zigzag_encode(px - cx));
        out.push(zigzag_encode(py - cy));
        cx = px;
        cy = py;
    }
    out
}

pub fn encode_linestring(pts: &[(i32, i32)]) -> Vec<u32> {
    if pts.len() < 2 {
        return Vec::new();
    }
    let mut out = Vec::with_capacity(2 + pts.len() * 2);
    out.push(cmd_integer(1, 1));
    out.push(zigzag_encode(pts[0].0));
    out.push(zigzag_encode(pts[0].1));
    let mut cx = pts[0].0;
    let mut cy = pts[0].1;
    out.push(cmd_integer(2, (pts.len() - 1) as u32));
    for &(px, py) in &pts[1..] {
        out.push(zigzag_encode(px - cx));
        out.push(zigzag_encode(py - cy));
        cx = px;
        cy = py;
    }
    out
}

pub fn encode_polygon_rings(rings: &[&[(i32, i32)]]) -> Vec<u32> {
    let mut out = Vec::new();
    let mut cx = 0i32;
    let mut cy = 0i32;
    for ring in rings {
        if ring.len() < 3 {
            continue;
        }
        out.push(cmd_integer(1, 1));
        out.push(zigzag_encode(ring[0].0 - cx));
        out.push(zigzag_encode(ring[0].1 - cy));
        cx = ring[0].0;
        cy = ring[0].1;

        out.push(cmd_integer(2, (ring.len() - 1) as u32));
        for &(px, py) in &ring[1..] {
            out.push(zigzag_encode(px - cx));
            out.push(zigzag_encode(py - cy));
            cx = px;
            cy = py;
        }
        out.push(cmd_integer(7, 1));
    }
    out
}

struct SplitMix64(u64);

impl SplitMix64 {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    fn range(&mut self, lo: i32, hi: i32) -> i32 {
        let span = (hi - lo + 1) as u64;
        lo + (self.next() % span) as i32
    }
}

fn add_key_val(
    layer: &mut Layer,
    key: &str,
    val: Value,
) -> (u32, u32) {
    let k_idx = match layer.keys.iter().position(|k| k == key) {
        Some(i) => i as u32,
        None => {
            layer.keys.push(key.to_string());
            (layer.keys.len() - 1) as u32
        }
    };
    let v_idx = match layer.values.iter().position(|v| v == &val) {
        Some(i) => i as u32,
        None => {
            layer.values.push(val);
            (layer.values.len() - 1) as u32
        }
    };
    (k_idx, v_idx)
}

fn str_val(s: &str) -> Value {
    Value {
        string_value: Some(s.to_string()),
        ..Default::default()
    }
}

fn int_val(n: i64) -> Value {
    Value {
        int_value: Some(n),
        ..Default::default()
    }
}

/// Synthesize a realistic, multi-layer Mapbox Vector Tile (extent = 4096) and zlib-compress it.
pub fn build_synthetic_mvt_zlib(seed: u64) -> Vec<u8> {
    let mut rng = SplitMix64(seed);
    let mut layers = Vec::new();

    // 1. Water layer (river channel + lake with island hole)
    {
        let mut water = Layer {
            name: "water".to_string(),
            version: 2,
            extent: Some(4096),
            ..Default::default()
        };
        let river_poly: Vec<(i32, i32)> = vec![
            (-64, 920),
            (920, 1180),
            (2048, 1680),
            (3180, 1980),
            (4160, 1740),
            (4160, 2260),
            (3120, 2480),
            (1960, 2140),
            (860, 1660),
            (-64, 1440),
        ];
        // CW outer, CCW island hole
        let lake_outer = vec![(2650, 420), (3780, 420), (3880, 1280), (2720, 1340)];
        let island_hole = vec![(3100, 720), (3080, 1020), (3440, 1040), (3460, 740)];

        let (k, v) = add_key_val(&mut water, "class", str_val("river"));
        water.features.push(Feature {
            id: Some(101),
            tags: vec![k, v],
            geom_type: Some(GeomType::Polygon as i32),
            geometry: encode_polygon_rings(&[&river_poly]),
        });
        let (k2, v2) = add_key_val(&mut water, "class", str_val("lake"));
        water.features.push(Feature {
            id: Some(102),
            tags: vec![k2, v2],
            geom_type: Some(GeomType::Polygon as i32),
            geometry: encode_polygon_rings(&[&lake_outer, &island_hole]),
        });
        layers.push(water);
    }

    // 2. Landuse parks & plazas
    {
        let mut landuse = Layer {
            name: "landuse".to_string(),
            version: 2,
            extent: Some(4096),
            ..Default::default()
        };
        let parks = [
            (220, 260, 980, 780, "park"),
            (1260, 2500, 2180, 3360, "park"),
            (2680, 2720, 3760, 3680, "meadow"),
            (260, 2820, 980, 3740, "forest"),
        ];
        for (idx, &(x0, y0, x1, y1, kind)) in parks.iter().enumerate() {
            let poly = vec![(x0, y0), (x1, y0), (x1, y1), (x0, y1)];
            let (k, v) = add_key_val(&mut landuse, "class", str_val(kind));
            landuse.features.push(Feature {
                id: Some(200 + idx as u64),
                tags: vec![k, v],
                geom_type: Some(GeomType::Polygon as i32),
                geometry: encode_polygon_rings(&[&poly]),
            });
        }
        layers.push(landuse);
    }

    // 3. Buildings layer (urban blocks avoiding water)
    {
        let mut bldg = Layer {
            name: "building".to_string(),
            version: 2,
            extent: Some(4096),
            ..Default::default()
        };
        let mut fid = 1000u64;
        for gy in 0..10 {
            for gx in 0..10 {
                let cx = 220 + gx * 390 + rng.range(-35, 35);
                let cy = 220 + gy * 390 + rng.range(-35, 35);
                // Keep clear of river center band
                if (cy - (1180 + cx / 4)).abs() < 340 {
                    continue;
                }
                let w = rng.range(70, 145);
                let h = rng.range(60, 130);
                let height_m = rng.range(6, 48) as i64;
                let poly = vec![
                    (cx - w, cy - h),
                    (cx + w, cy - h),
                    (cx + w, cy + h),
                    (cx - w, cy + h),
                ];
                let (kh, vh) = add_key_val(&mut bldg, "render_height", int_val(height_m));
                bldg.features.push(Feature {
                    id: Some(fid),
                    tags: vec![kh, vh],
                    geom_type: Some(GeomType::Polygon as i32),
                    geometry: encode_polygon_rings(&[&poly]),
                });
                fid += 1;
            }
        }
        layers.push(bldg);
    }

    // 4. Transportation / roads layer (highway + arterial grid + curved boulevards)
    {
        let mut roads = Layer {
            name: "transportation".to_string(),
            version: 2,
            extent: Some(4096),
            ..Default::default()
        };
        let road_specs: &[(&str, &str, &[(i32, i32)])] = &[
            ("motorway", "I-95 Express", &[(-64, 540), (1024, 620), (2048, 860), (3100, 1480), (4160, 2900)]),
            ("primary", "Market St", &[(-64, 2460), (960, 2420), (2048, 2560), (3140, 2520), (4160, 2460)]),
            ("primary", "Harbor Ave", &[(1420, -64), (1460, 1100), (1540, 2240), (1480, 3240), (1440, 4160)]),
            ("secondary", "Oak Blvd", &[(-64, 3420), (1100, 3440), (2240, 3380), (3360, 3440), (4160, 3400)]),
            ("secondary", "Cedar Way", &[(2520, -64), (2540, 1200), (2490, 2320), (2560, 3380), (2580, 4160)]),
            ("secondary", "Pine St", &[(640, -64), (660, 1080), (620, 2180), (680, 3300), (690, 4160)]),
            ("residential", "Elm Ln", &[(1480, 1020), (1860, 1040), (2240, 1080), (2520, 1100)]),
            ("residential", "Maple Ct", &[(640, 2920), (1080, 2940), (1480, 2900), (2040, 2960)]),
            ("residential", "Birch Rd", &[(2560, 2060), (3080, 2020), (3540, 2100), (4160, 2120)]),
            ("residential", "Spruce Pl", &[(3440, 1460), (3460, 2200), (3420, 3040), (3460, 4160)]),
        ];
        for (i, &(cls, name, pts)) in road_specs.iter().enumerate() {
            let (kc, vc) = add_key_val(&mut roads, "class", str_val(cls));
            let (kn, vn) = add_key_val(&mut roads, "name", str_val(name));
            roads.features.push(Feature {
                id: Some(2000 + i as u64),
                tags: vec![kc, vc, kn, vn],
                geom_type: Some(GeomType::LineString as i32),
                geometry: encode_linestring(pts),
            });
        }
        layers.push(roads);
    }

    // 5. POI labels layer (dense points triggering greedy collision grid)
    {
        let mut pois = Layer {
            name: "poi".to_string(),
            version: 2,
            extent: Some(4096),
            ..Default::default()
        };
        let names = [
            "Central Station", "City Hall", "Botanic Garden", "Science Museum",
            "Riverfront Park", "Grand Library", "Harbor Ferry", "Civic Plaza",
            "Metro North", "Tech Hub", "Art Gallery", "Old Market",
            "Bay View", "Summit Tower", "Oak Square", "Cedar Clinic",
            "Pine School", "Maple Cafe", "Birch Theatre", "Spruce Mall",
            "Union Dock", "Clocktower", "South Gate", "West Pier",
        ];
        for (i, &label) in names.iter().enumerate() {
            let px = rng.range(180, 3920);
            let py = rng.range(180, 3920);
            let rank = (i % 5) as i64 + 1;
            let (kn, vn) = add_key_val(&mut pois, "name", str_val(label));
            let (kr, vr) = add_key_val(&mut pois, "rank", int_val(rank));
            pois.features.push(Feature {
                id: Some(3000 + i as u64),
                tags: vec![kn, vn, kr, vr],
                geom_type: Some(GeomType::Point as i32),
                geometry: encode_points(&[(px, py)]),
            });
        }
        layers.push(pois);
    }

    let tile = Tile { layers };
    let raw = tile.encode_to_vec();
    miniz_oxide::deflate::compress_to_vec_zlib(&raw, 6)
}

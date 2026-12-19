use crate::mvt_proto::{zigzag_decode, Feature, GeomType, Layer, Tile, Value};
use glam::Vec2;
use miniz_oxide::inflate::decompress_to_vec_zlib;
use prost::Message;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RoadClass {
    Motorway,
    Primary,
    Secondary,
    Residential,
}

#[derive(Clone, Debug)]
pub struct DecodedPolygon {
    pub id: u64,
    pub layer_kind: u8, // 0=water, 1=park, 2=building
    pub height: i64,
    pub outer: Vec<Vec2>,
    pub holes: Vec<Vec<Vec2>>,
}

#[derive(Clone, Debug)]
pub struct DecodedRoad {
    pub id: u64,
    pub class: RoadClass,
    pub name: String,
    pub points: Vec<Vec2>,
}

#[derive(Clone, Debug)]
pub struct DecodedPoi {
    pub id: u64,
    pub pos: Vec2,
    pub rank: i32,
    pub name: String,
}

pub struct DecodedScene {
    pub polygons: Vec<DecodedPolygon>,
    pub roads: Vec<DecodedRoad>,
    pub pois: Vec<DecodedPoi>,
    pub total_commands: usize,
    pub total_vertices: usize,
}

pub fn decode_mvt_geometry(
    geom: &[u32],
    geom_type: GeomType,
    extent: f32,
    tile_px: f32,
) -> (Vec<Vec<Vec2>>, usize) {
    let scale = tile_px / extent;
    let mut rings: Vec<Vec<Vec2>> = Vec::new();
    let mut cur: Vec<Vec2> = Vec::new();
    let mut cx = 0i32;
    let mut cy = 0i32;
    let mut idx = 0usize;
    let mut cmd_count = 0usize;

    while idx < geom.len() {
        let header = geom[idx];
        idx += 1;
        let cmd_id = header & 0x7;
        let count = (header >> 3) as usize;
        cmd_count += 1;

        match cmd_id {
            1 => {
                // MoveTo
                for _ in 0..count {
                    if idx + 1 >= geom.len() {
                        break;
                    }
                    let dx = zigzag_decode(geom[idx]);
                    let dy = zigzag_decode(geom[idx + 1]);
                    idx += 2;
                    cx += dx;
                    cy += dy;
                    if geom_type == GeomType::Point {
                        rings.push(vec![Vec2::new(cx as f32 * scale, cy as f32 * scale)]);
                    } else {
                        if !cur.is_empty() {
                            rings.push(core::mem::take(&mut cur));
                        }
                        cur.push(Vec2::new(cx as f32 * scale, cy as f32 * scale));
                    }
                }
            }
            2 => {
                // LineTo
                for _ in 0..count {
                    if idx + 1 >= geom.len() {
                        break;
                    }
                    let dx = zigzag_decode(geom[idx]);
                    let dy = zigzag_decode(geom[idx + 1]);
                    idx += 2;
                    cx += dx;
                    cy += dy;
                    cur.push(Vec2::new(cx as f32 * scale, cy as f32 * scale));
                }
            }
            7 => {
                // ClosePath
                if !cur.is_empty() {
                    rings.push(core::mem::take(&mut cur));
                }
            }
            _ => break,
        }
    }

    if !cur.is_empty() {
        rings.push(cur);
    }

    (rings, cmd_count)
}

#[inline]
pub fn signed_ring_area(ring: &[Vec2]) -> f32 {
    if ring.len() < 3 {
        return 0.0;
    }
    let mut sum = 0.0f32;
    for i in 0..ring.len() {
        let a = ring[i];
        let b = ring[(i + 1) % ring.len()];
        sum += a.x * b.y - b.x * a.y;
    }
    0.5 * sum
}

fn lookup_tag<'a>(layer: &'a Layer, feat: &Feature, key: &str) -> Option<&'a Value> {
    let mut i = 0;
    while i + 1 < feat.tags.len() {
        let k_idx = feat.tags[i] as usize;
        let v_idx = feat.tags[i + 1] as usize;
        if let (Some(k), Some(v)) = (layer.keys.get(k_idx), layer.values.get(v_idx)) {
            if k == key {
                return Some(v);
            }
        }
        i += 2;
    }
    None
}

pub fn decode_mvt_zlib_tile(zlib_bytes: &[u8], tile_px: f32) -> Result<DecodedScene, &'static str> {
    let raw = decompress_to_vec_zlib(zlib_bytes).map_err(|_| "zlib inflate failed")?;
    let tile = Tile::decode(raw.as_slice()).map_err(|_| "prost decode failed")?;

    let mut scene = DecodedScene {
        polygons: Vec::new(),
        roads: Vec::new(),
        pois: Vec::new(),
        total_commands: 0,
        total_vertices: 0,
    };

    for layer in &tile.layers {
        let extent = layer.extent.unwrap_or(4096) as f32;
        let layer_kind = match layer.name.as_str() {
            "water" => 0,
            "landuse" => 1,
            "building" => 2,
            _ => 3,
        };

        for feat in &layer.features {
            let gtype = match feat.geom_type {
                Some(1) => GeomType::Point,
                Some(2) => GeomType::LineString,
                Some(3) => GeomType::Polygon,
                _ => GeomType::Unknown,
            };
            let (rings, cmds) = decode_mvt_geometry(&feat.geometry, gtype, extent, tile_px);
            scene.total_commands += cmds;
            for r in &rings {
                scene.total_vertices += r.len();
            }

            match gtype {
                GeomType::Polygon => {
                    let height = lookup_tag(layer, feat, "render_height")
                        .and_then(|v| v.int_value)
                        .unwrap_or(0);
                    let mut cur_outer: Option<Vec<Vec2>> = None;
                    let mut cur_holes: SmallVec<[Vec<Vec2>; 4]> = SmallVec::new();
                    for ring in rings {
                        let area = signed_ring_area(&ring);
                        // MVT v2.1: positive area (CW in screen Y-down) is exterior; negative is interior hole
                        if area >= 0.0 {
                            if let Some(outer) = cur_outer.take() {
                                scene.polygons.push(DecodedPolygon {
                                    id: feat.id.unwrap_or(0),
                                    layer_kind,
                                    height,
                                    outer,
                                    holes: cur_holes.drain(..).collect(),
                                });
                            }
                            cur_outer = Some(ring);
                        } else if cur_outer.is_some() {
                            cur_holes.push(ring);
                        }
                    }
                    if let Some(outer) = cur_outer {
                        scene.polygons.push(DecodedPolygon {
                            id: feat.id.unwrap_or(0),
                            layer_kind,
                            height,
                            outer,
                            holes: cur_holes.into_iter().collect(),
                        });
                    }
                }
                GeomType::LineString => {
                    let cls = match lookup_tag(layer, feat, "class")
                        .and_then(|v| v.string_value.as_deref())
                    {
                        Some("motorway") => RoadClass::Motorway,
                        Some("primary") => RoadClass::Primary,
                        Some("secondary") => RoadClass::Secondary,
                        _ => RoadClass::Residential,
                    };
                    let name = lookup_tag(layer, feat, "name")
                        .and_then(|v| v.string_value.clone())
                        .unwrap_or_default();
                    for line in rings {
                        if line.len() >= 2 {
                            scene.roads.push(DecodedRoad {
                                id: feat.id.unwrap_or(0),
                                class: cls,
                                name: name.clone(),
                                points: line,
                            });
                        }
                    }
                }
                GeomType::Point => {
                    let name = lookup_tag(layer, feat, "name")
                        .and_then(|v| v.string_value.clone())
                        .unwrap_or_default();
                    let rank = lookup_tag(layer, feat, "rank")
                        .and_then(|v| v.int_value)
                        .unwrap_or(5) as i32;
                    for pt_ring in rings {
                        if let Some(&pos) = pt_ring.first() {
                            scene.pois.push(DecodedPoi {
                                id: feat.id.unwrap_or(0),
                                pos,
                                rank,
                                name: name.clone(),
                            });
                        }
                    }
                }
                GeomType::Unknown => {}
            }
        }
    }

    Ok(scene)
}

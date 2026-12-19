use byteorder::{BigEndian, LittleEndian, ReadBytesExt, WriteBytesExt};
use std::io::Cursor;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Point2D {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct BBox {
    pub xmin: f64,
    pub ymin: f64,
    pub xmax: f64,
    pub ymax: f64,
}

impl BBox {
    pub fn empty() -> Self {
        Self {
            xmin: f64::INFINITY,
            ymin: f64::INFINITY,
            xmax: f64::NEG_INFINITY,
            ymax: f64::NEG_INFINITY,
        }
    }

    pub fn expand(&mut self, p: Point2D) {
        if p.x < self.xmin { self.xmin = p.x; }
        if p.y < self.ymin { self.ymin = p.y; }
        if p.x > self.xmax { self.xmax = p.x; }
        if p.y > self.ymax { self.ymax = p.y; }
    }

    pub fn union(&mut self, other: BBox) {
        if other.xmin < self.xmin { self.xmin = other.xmin; }
        if other.ymin < self.ymin { self.ymin = other.ymin; }
        if other.xmax > self.xmax { self.xmax = other.xmax; }
        if other.ymax > self.ymax { self.ymax = other.ymax; }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct PolygonRecord {
    pub record_number: i32,
    pub bbox: BBox,
    pub parts: Vec<i32>,
    pub points: Vec<Point2D>,
}

/// Signed shoelace area; ESRI Shapefile specifies CW (<0) for outer shells, CCW (>0) for holes.
pub fn ring_signed_area(pts: &[Point2D]) -> f64 {
    if pts.len() < 4 {
        return 0.0;
    }
    let mut sum = 0.0f64;
    for i in 0..pts.len() - 1 {
        sum += pts[i].x * pts[i + 1].y - pts[i + 1].x * pts[i].y;
    }
    0.5 * sum
}

fn write_main_header(out: &mut Vec<u8>, file_len_words: i32, shape_type: i32, bbox: BBox) {
    let _ = out.write_i32::<BigEndian>(9994);
    for _ in 0..5 {
        let _ = out.write_i32::<BigEndian>(0);
    }
    let _ = out.write_i32::<BigEndian>(file_len_words);
    let _ = out.write_i32::<LittleEndian>(1000);
    let _ = out.write_i32::<LittleEndian>(shape_type);
    let _ = out.write_f64::<LittleEndian>(bbox.xmin);
    let _ = out.write_f64::<LittleEndian>(bbox.ymin);
    let _ = out.write_f64::<LittleEndian>(bbox.xmax);
    let _ = out.write_f64::<LittleEndian>(bbox.ymax);
    for _ in 0..4 {
        let _ = out.write_f64::<LittleEndian>(0.0); // Zmin, Zmax, Mmin, Mmax
    }
}

pub fn encode_polygons(records: &[PolygonRecord]) -> (Vec<u8>, Vec<u8>, BBox) {
    let mut global_bbox = BBox::empty();
    for r in records {
        global_bbox.union(r.bbox);
    }

    let mut shp = Vec::with_capacity(100 + records.len() * 256);
    let mut shx = Vec::with_capacity(100 + records.len() * 8);
    write_main_header(&mut shp, 50, 5, global_bbox);
    write_main_header(&mut shx, 50 + (records.len() as i32) * 4, 5, global_bbox);

    for r in records {
        let rec_off_words = (shp.len() / 2) as i32;
        let num_parts = r.parts.len() as i32;
        let num_points = r.points.len() as i32;
        let content_bytes = 4 + 32 + 4 + 4 + r.parts.len() * 4 + r.points.len() * 16;
        let content_words = (content_bytes / 2) as i32;

        // .shp big-endian record header
        let _ = shp.write_i32::<BigEndian>(r.record_number);
        let _ = shp.write_i32::<BigEndian>(content_words);
        // .shx big-endian index entry
        let _ = shx.write_i32::<BigEndian>(rec_off_words);
        let _ = shx.write_i32::<BigEndian>(content_words);

        // .shp little-endian Polygon body
        let _ = shp.write_i32::<LittleEndian>(5);
        let _ = shp.write_f64::<LittleEndian>(r.bbox.xmin);
        let _ = shp.write_f64::<LittleEndian>(r.bbox.ymin);
        let _ = shp.write_f64::<LittleEndian>(r.bbox.xmax);
        let _ = shp.write_f64::<LittleEndian>(r.bbox.ymax);
        let _ = shp.write_i32::<LittleEndian>(num_parts);
        let _ = shp.write_i32::<LittleEndian>(num_points);
        for &p in &r.parts {
            let _ = shp.write_i32::<LittleEndian>(p);
        }
        for pt in &r.points {
            let _ = shp.write_f64::<LittleEndian>(pt.x);
            let _ = shp.write_f64::<LittleEndian>(pt.y);
        }
    }

    let shp_words = (shp.len() / 2) as i32;
    let be_len = shp_words.to_be_bytes();
    shp[24..28].copy_from_slice(&be_len);

    (shp, shx, global_bbox)
}

pub fn decode_polygons(shp: &[u8], shx: &[u8]) -> Option<Vec<PolygonRecord>> {
    if shp.len() < 100 || shx.len() < 100 {
        return None;
    }
    let mut shp_hdr = Cursor::new(&shp[0..100]);
    if shp_hdr.read_i32::<BigEndian>().ok()? != 9994 {
        return None;
    }
    let n_recs = (shx.len() - 100) / 8;
    let mut out = Vec::with_capacity(n_recs);

    for i in 0..n_recs {
        let mut idx = Cursor::new(&shx[100 + i * 8..100 + (i + 1) * 8]);
        let off_bytes = (idx.read_i32::<BigEndian>().ok()? as usize) * 2;
        let words = idx.read_i32::<BigEndian>().ok()?;
        if off_bytes + 8 + (words as usize) * 2 > shp.len() {
            return None;
        }
        let mut rh = Cursor::new(&shp[off_bytes..off_bytes + 8]);
        let record_number = rh.read_i32::<BigEndian>().ok()?;
        let rec_words = rh.read_i32::<BigEndian>().ok()?;
        if rec_words != words {
            return None;
        }
        let mut body = Cursor::new(&shp[off_bytes + 8..off_bytes + 8 + (words as usize) * 2]);
        if body.read_i32::<LittleEndian>().ok()? != 5 {
            return None;
        }
        let bbox = BBox {
            xmin: body.read_f64::<LittleEndian>().ok()?,
            ymin: body.read_f64::<LittleEndian>().ok()?,
            xmax: body.read_f64::<LittleEndian>().ok()?,
            ymax: body.read_f64::<LittleEndian>().ok()?,
        };
        let num_parts = body.read_i32::<LittleEndian>().ok()? as usize;
        let num_points = body.read_i32::<LittleEndian>().ok()? as usize;
        let mut parts = Vec::with_capacity(num_parts);
        for _ in 0..num_parts {
            parts.push(body.read_i32::<LittleEndian>().ok()?);
        }
        let mut points = Vec::with_capacity(num_points);
        for _ in 0..num_points {
            points.push(Point2D {
                x: body.read_f64::<LittleEndian>().ok()?,
                y: body.read_f64::<LittleEndian>().ok()?,
            });
        }
        out.push(PolygonRecord {
            record_number,
            bbox,
            parts,
            points,
        });
    }
    Some(out)
}

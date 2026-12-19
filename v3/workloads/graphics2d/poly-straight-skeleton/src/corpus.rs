use crate::skeleton::WeightedPolygon;
use glam::DVec2;
use std::f64::consts::PI;

fn pt(x: f64, y: f64) -> DVec2 {
    DVec2::new(x, y)
}

fn uniform_weights(n: usize, w: f64) -> Vec<f64> {
    vec![w; n]
}

/// Builds 12 diverse architectural & CAD footprints (concave wings, star/gear polygons,
/// asymmetric weighted roof pitches, single-courtyard and twin-courtyard holed buildings).
pub fn build_polygon_corpus() -> Vec<WeightedPolygon> {
    let mut out = Vec::with_capacity(12);

    // 1. Asymmetric L-wing building
    let l_pts = vec![
        pt(0.0, 0.0),
        pt(26.0, 0.0),
        pt(26.0, 9.0),
        pt(11.0, 9.0),
        pt(11.0, 22.0),
        pt(0.0, 22.0),
    ];
    out.push(WeightedPolygon {
        name: "asymmetric-L",
        outer_weights: uniform_weights(l_pts.len(), 1.0),
        outer: l_pts,
        holes: Vec::new(),
    });

    // 2. U-shaped courtyard residence
    let u_pts = vec![
        pt(0.0, 0.0),
        pt(32.0, 0.0),
        pt(32.0, 24.0),
        pt(23.0, 24.0),
        pt(23.0, 9.0),
        pt(9.0, 9.0),
        pt(9.0, 24.0),
        pt(0.0, 24.0),
    ];
    out.push(WeightedPolygon {
        name: "u-courtyard",
        outer_weights: uniform_weights(u_pts.len(), 1.0),
        outer: u_pts,
        holes: Vec::new(),
    });

    // 3. H-plan civic hall with varied roof pitches
    let h_pts = vec![
        pt(0.0, 0.0),
        pt(9.0, 0.0),
        pt(9.0, 10.0),
        pt(21.0, 10.0),
        pt(21.0, 0.0),
        pt(30.0, 0.0),
        pt(30.0, 28.0),
        pt(21.0, 28.0),
        pt(21.0, 18.0),
        pt(9.0, 18.0),
        pt(9.0, 28.0),
        pt(0.0, 28.0),
    ];
    let h_w = vec![1.2, 1.0, 0.85, 1.0, 1.2, 1.0, 1.2, 1.0, 0.85, 1.0, 1.2, 1.0];
    out.push(WeightedPolygon {
        name: "h-civic-weighted",
        outer: h_pts,
        outer_weights: h_w,
        holes: Vec::new(),
    });

    // 4. T-plan cross-wing with chamfered corners
    let t_pts = vec![
        pt(10.0, 0.0),
        pt(20.0, 0.0),
        pt(20.0, 14.0),
        pt(32.0, 14.0),
        pt(34.0, 16.0),
        pt(34.0, 24.0),
        pt(32.0, 26.0),
        pt(-2.0, 26.0),
        pt(-4.0, 24.0),
        pt(-4.0, 16.0),
        pt(-2.0, 14.0),
        pt(10.0, 14.0),
    ];
    out.push(WeightedPolygon {
        name: "chamfered-T",
        outer_weights: uniform_weights(t_pts.len(), 1.0),
        outer: t_pts,
        holes: Vec::new(),
    });

    // 5. Concave 7-pointed star pavilion
    let mut star_pts = Vec::with_capacity(14);
    for i in 0..14 {
        let ang = (i as f64) * PI / 7.0;
        let r = if i % 2 == 0 { 22.0 } else { 9.5 };
        star_pts.push(pt(r * ang.cos(), r * ang.sin()));
    }
    out.push(WeightedPolygon {
        name: "star-7pt",
        outer_weights: uniform_weights(star_pts.len(), 1.0),
        outer: star_pts,
        holes: Vec::new(),
    });

    // 6. E-plan 3-wing laboratory comb
    let e_pts = vec![
        pt(0.0, 0.0),
        pt(28.0, 0.0),
        pt(28.0, 7.0),
        pt(10.0, 7.0),
        pt(10.0, 13.0),
        pt(24.0, 13.0),
        pt(24.0, 19.0),
        pt(10.0, 19.0),
        pt(10.0, 25.0),
        pt(28.0, 25.0),
        pt(28.0, 32.0),
        pt(0.0, 32.0),
    ];
    out.push(WeightedPolygon {
        name: "e-comb-lab",
        outer_weights: uniform_weights(e_pts.len(), 1.0),
        outer: e_pts,
        holes: Vec::new(),
    });

    // 7. Octagonal ring with CW inner square atrium hole (hole-merging split events!)
    let mut oct_outer = Vec::with_capacity(8);
    for i in 0..8 {
        let ang = (i as f64) * PI / 4.0 + PI / 8.0;
        oct_outer.push(pt(24.0 * ang.cos(), 24.0 * ang.sin()));
    }
    // CW hole!
    let oct_hole = vec![pt(-7.0, -7.0), pt(-7.0, 7.0), pt(7.0, 7.0), pt(7.0, -7.0)];
    out.push(WeightedPolygon {
        name: "octagon-atrium-hole",
        outer_weights: uniform_weights(oct_outer.len(), 1.0),
        outer: oct_outer,
        holes: vec![(oct_hole, uniform_weights(4, 1.15))],
    });

    // 8. Rectangular perimeter with asymmetric off-center CW courtyard hole & mixed weights
    let rect_outer = vec![pt(0.0, 0.0), pt(40.0, 0.0), pt(40.0, 28.0), pt(0.0, 28.0)];
    let rect_hole = vec![pt(10.0, 7.0), pt(10.0, 19.0), pt(27.0, 19.0), pt(27.0, 7.0)];
    out.push(WeightedPolygon {
        name: "cloister-weighted-hole",
        outer: rect_outer,
        outer_weights: vec![1.0, 1.25, 1.0, 0.9],
        holes: vec![(rect_hole, vec![1.1, 0.95, 1.1, 0.95])],
    });

    // 9. 10-tooth notched gear polygon (20 reflex vertices!)
    let mut gear_pts = Vec::with_capacity(40);
    for i in 0..10 {
        let a0 = (i as f64) * (2.0 * PI / 10.0);
        let a1 = a0 + 0.14;
        let a2 = a0 + 0.24;
        let a3 = a0 + 0.44;
        let r_in = 15.0;
        let r_out = 21.5;
        gear_pts.push(pt(r_in * a0.cos(), r_in * a0.sin()));
        gear_pts.push(pt(r_out * a1.cos(), r_out * a1.sin()));
        gear_pts.push(pt(r_out * a2.cos(), r_out * a2.sin()));
        gear_pts.push(pt(r_in * a3.cos(), r_in * a3.sin()));
    }
    out.push(WeightedPolygon {
        name: "gear-10-tooth",
        outer_weights: uniform_weights(gear_pts.len(), 1.0),
        outer: gear_pts,
        holes: Vec::new(),
    });

    // 10. Cathedral nave + transepts + polygonal apse floorplan
    let cath_pts = vec![
        pt(-6.0, 0.0),
        pt(6.0, 0.0),
        pt(6.0, 18.0),
        pt(18.0, 18.0),
        pt(18.0, 28.0),
        pt(6.0, 28.0),
        pt(6.0, 38.0),
        pt(3.5, 43.0),
        pt(-3.5, 43.0),
        pt(-6.0, 38.0),
        pt(-6.0, 28.0),
        pt(-18.0, 28.0),
        pt(-18.0, 18.0),
        pt(-6.0, 18.0),
    ];
    out.push(WeightedPolygon {
        name: "cathedral-plan",
        outer_weights: uniform_weights(cath_pts.len(), 1.0),
        outer: cath_pts,
        holes: Vec::new(),
    });

    // 11. Stepped Z-plan terraced complex
    let z_pts = vec![
        pt(0.0, 0.0),
        pt(22.0, 0.0),
        pt(22.0, 10.0),
        pt(34.0, 10.0),
        pt(34.0, 20.0),
        pt(44.0, 20.0),
        pt(44.0, 30.0),
        pt(20.0, 30.0),
        pt(20.0, 20.0),
        pt(8.0, 20.0),
        pt(8.0, 10.0),
        pt(0.0, 10.0),
    ];
    out.push(WeightedPolygon {
        name: "stepped-z-terrace",
        outer_weights: uniform_weights(z_pts.len(), 1.0),
        outer: z_pts,
        holes: Vec::new(),
    });

    // 12. Twin-courtyard institutional campus (outer CCW + 2 inner CW holes!)
    let campus_outer = vec![
        pt(0.0, 0.0),
        pt(54.0, 0.0),
        pt(54.0, 28.0),
        pt(0.0, 28.0),
    ];
    let hole_left = vec![pt(7.0, 7.0), pt(7.0, 21.0), pt(22.0, 21.0), pt(22.0, 7.0)];
    let hole_right = vec![pt(32.0, 7.0), pt(32.0, 21.0), pt(47.0, 21.0), pt(47.0, 7.0)];
    out.push(WeightedPolygon {
        name: "twin-courtyard-campus",
        outer_weights: uniform_weights(campus_outer.len(), 1.0),
        outer: campus_outer,
        holes: vec![
            (hole_left, uniform_weights(4, 1.0)),
            (hole_right, uniform_weights(4, 1.0)),
        ],
    });

    out
}

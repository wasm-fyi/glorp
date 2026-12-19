use alloc::vec;
use alloc::vec::Vec;
use smallvec::SmallVec;

use crate::planar::PlanarTriangulation;

#[inline]
fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

#[derive(Clone, Copy)]
struct Tri {
    a: usize,
    b: usize,
    c: usize,
}

/// Builds a maximal planar triangulation via face subdivision + Delaunay-like edge flips
/// so the resulting graph has diverse vertex degrees and non-trivial 3-tree realizers.
pub fn build_flipped_triangulation(n: usize, flip_rounds: usize, seed: u64) -> PlanarTriangulation {
    let mut rng = seed;
    let mut adj = vec![SmallVec::<[u16; 12]>::new(); n];
    adj[0].extend_from_slice(&[1, 2]);
    adj[1].extend_from_slice(&[2, 0]);
    adj[2].extend_from_slice(&[0, 1]);

    let mut g = PlanarTriangulation {
        n,
        v1: 0,
        v2: 1,
        vn: 2,
        adj,
    };

    let mut faces = Vec::<Tri>::with_capacity(2 * n);
    faces.push(Tri { a: 0, b: 1, c: 2 });

    // Subdivide existing internal triangles
    for w in 3..n {
        let f_idx = if (splitmix64(&mut rng) & 3) == 0 {
            (splitmix64(&mut rng) as usize) % faces.len()
        } else {
            // Bias toward recent faces for deep nested triangulations
            let span = faces.len().min(8);
            faces.len() - 1 - ((splitmix64(&mut rng) as usize) % span)
        };
        let tri = faces[f_idx];
        g.insert_after(tri.a, tri.b, w);
        g.insert_after(tri.b, tri.c, w);
        g.insert_after(tri.c, tri.a, w);
        g.adj[w].extend_from_slice(&[tri.a as u16, tri.b as u16, tri.c as u16]);

        faces[f_idx] = Tri {
            a: tri.a,
            b: tri.b,
            c: w,
        };
        faces.push(Tri {
            a: tri.b,
            b: tri.c,
            c: w,
        });
        faces.push(Tri {
            a: tri.c,
            b: tri.a,
            c: w,
        });
    }

    // Perform randomized internal edge flips to break Apollonian tree structure
    for _ in 0..flip_rounds {
        let a = (splitmix64(&mut rng) as usize) % n;
        let deg = g.adj[a].len();
        if deg <= 3 {
            continue;
        }
        let b = g.adj[a][(splitmix64(&mut rng) as usize) % deg] as usize;
        // Never flip an outer triangle edge
        if (a <= 2) && (b <= 2) {
            continue;
        }
        let c = g.next_ccw(a, b);
        let d = g.next_ccw(b, a);
        if c == d || g.has_edge(c, d) {
            continue;
        }
        // Check that (a, b, c) and (b, a, d) are indeed the two adjacent triangles
        if g.next_ccw(b, c) != a || g.next_ccw(a, d) != b {
            continue;
        }
        // Flip (a, b) -> (c, d)
        g.remove_neighbor(a, b);
        g.remove_neighbor(b, a);
        g.insert_after(c, a, d);
        g.insert_after(d, b, c);
    }

    g
}

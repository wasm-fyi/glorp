use std::fmt::Write;

pub const NUM_ROUTES: usize = 10_243; // Prime >= 10,000 for full-cycle CHD probing

pub struct RouteEntry {
    pub path: String,
    pub target_id: u32,
    pub status_code: u16,
}

pub fn generate_cdn_routes() -> Vec<RouteEntry> {
    let categories = [
        "docs", "api", "cdn", "media", "static", "blog", "sdk", "edge",
    ];
    let exts = ["html", "json", "webp", "js", "css", "woff2"];
    let statuses = [301u16, 302u16, 307u16, 308u16];

    let mut routes = Vec::with_capacity(NUM_ROUTES);
    let mut s = String::with_capacity(64);
    for i in 0..NUM_ROUTES {
        s.clear();
        let cat = categories[i % categories.len()];
        let ext = exts[(i / 7) % exts.len()];
        let bucket = (i * 31 + 17) % 1000;
        let _ = match i % 4 {
            0 => write!(s, "/v1/{}/guide-{:04}-{:03}.{}", cat, i, bucket, ext),
            1 => write!(s, "/legacy/{}/{:02}/item-{}", cat, (i % 12) + 1, i),
            2 => write!(s, "/assets/{}/shard-{:02}/blob-{:05x}.{}", cat, i & 31, i * 2654435761u32 as usize & 0xFFFFF, ext),
            _ => write!(s, "/r/{}/redirect-{}", cat, i),
        };
        routes.push(RouteEntry {
            path: s.clone(),
            target_id: (100_000 + i * 7) as u32,
            status_code: statuses[(i * 3) % statuses.len()],
        });
    }
    routes
}

module main;

import types;
import tree;
import flex;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn bool approx_eq(double a, double b) @inline {
    double d = a - b;
    if (d < 0.0) d = -d;
    return d < 1e-4;
}

FlexTree g_tree;

fn bool verify_golden_flexbox(ulong* checksum) {
    // Golden 1: Row 1:2:1 flex-grow + gap + padding
    g_tree.reset();
    FlexStyle rs = types::default_style();
    rs.width = 440.0;
    rs.height = 100.0;
    rs.padding = { 10.0, 10.0, 10.0, 10.0 }; // inner = 420 x 80
    rs.main_gap = 10.0;                      // 2 gaps = 20 -> flex space = 400
    int root = g_tree.add_node(-1, rs);

    FlexStyle c1 = types::default_style();
    c1.flex_grow = 1.0;
    c1.flex_basis = 0.0;
    int n1 = g_tree.add_node(root, c1);

    FlexStyle c2 = types::default_style();
    c2.flex_grow = 2.0;
    c2.flex_basis = 0.0;
    int n2 = g_tree.add_node(root, c2);

    FlexStyle c3 = types::default_style();
    c3.flex_grow = 1.0;
    c3.flex_basis = 0.0;
    int n3 = g_tree.add_node(root, c3);

    ulong lh1 = flex::solve_flexbox(&g_tree, root, 440.0, 100.0);
    if (!approx_eq(g_tree.nodes[n1].layout.width, 100.0) ||
        !approx_eq(g_tree.nodes[n2].layout.width, 200.0) ||
        !approx_eq(g_tree.nodes[n3].layout.width, 100.0) ||
        !approx_eq(g_tree.nodes[n2].layout.x, 120.0) ||
        !approx_eq(g_tree.nodes[n3].layout.x, 330.0) ||
        !approx_eq(g_tree.nodes[n1].layout.height, 80.0)) {
        return false;
    }
    *checksum = fnv1a64_u64(*checksum, lh1);

    // Golden 2: Flex-shrink with min-width clamping freeze loop
    g_tree.reset();
    FlexStyle rs2 = types::default_style();
    rs2.width = 300.0;
    rs2.height = 60.0;
    int r2 = g_tree.add_node(-1, rs2);

    FlexStyle s1 = types::default_style();
    s1.flex_basis = 200.0;
    s1.flex_shrink = 1.0;
    s1.min_width = 160.0; // clamps at 160 instead of shrinking by 100!
    int a1 = g_tree.add_node(r2, s1);

    FlexStyle s2 = types::default_style();
    s2.flex_basis = 200.0;
    s2.flex_shrink = 1.0;
    s2.min_width = 50.0; // must absorb remaining 60 -> 140
    int a2 = g_tree.add_node(r2, s2);

    ulong lh2 = flex::solve_flexbox(&g_tree, r2, 300.0, 60.0);
    if (!approx_eq(g_tree.nodes[a1].layout.width, 160.0) ||
        !approx_eq(g_tree.nodes[a2].layout.width, 140.0) ||
        !approx_eq(g_tree.nodes[a2].layout.x, 160.0)) {
        return false;
    }
    *checksum = fnv1a64_u64(*checksum, lh2);

    // Golden 3: Multi-line wrap + align-content: space-between + justify-content: center
    g_tree.reset();
    FlexStyle rs3 = types::default_style();
    rs3.width = 250.0;
    rs3.height = 200.0;
    rs3.wrap = FlexWrap.WRAP;
    rs3.justify_content = JustifyContent.CENTER;
    rs3.align_content = Align.SPACE_BETWEEN;
    rs3.align_items = Align.FLEX_START;
    int r3 = g_tree.add_node(-1, rs3);

    int[4] kids;
    for (int i = 0; i < 4; i++) {
        FlexStyle ks = types::default_style();
        ks.width = 100.0;
        ks.height = 40.0;
        kids[i] = g_tree.add_node(r3, ks);
    }
    ulong lh3 = flex::solve_flexbox(&g_tree, r3, 250.0, 200.0);
    // 2 items per line (200px wide centered in 250px -> x=25, 125). Line 1 y=0, Line 2 y=160.
    if (g_tree.nodes[r3].layout.line_count != 2 ||
        !approx_eq(g_tree.nodes[kids[0]].layout.x, 25.0) ||
        !approx_eq(g_tree.nodes[kids[0]].layout.y, 0.0) ||
        !approx_eq(g_tree.nodes[kids[2]].layout.x, 25.0) ||
        !approx_eq(g_tree.nodes[kids[2]].layout.y, 160.0)) {
        return false;
    }
    *checksum = fnv1a64_u64(*checksum, lh3);
    return true;
}

fn ulong run_procedural_ui_layout(ulong seed, double vw, double vh) {
    g_tree.reset();
    ulong rng = seed;

    FlexStyle root_st = types::default_style();
    root_st.direction = FlexDirection.COLUMN;
    root_st.width = vw;
    root_st.height = vh;
    root_st.padding = { 12.0, 12.0, 12.0, 12.0 };
    root_st.main_gap = 8.0;
    int root = g_tree.add_node(-1, root_st);

    // Header toolbar (row, space-between, center)
    FlexStyle hdr_st = types::default_style();
    hdr_st.direction = FlexDirection.ROW;
    hdr_st.height = 48.0;
    hdr_st.justify_content = JustifyContent.SPACE_BETWEEN;
    hdr_st.align_items = Align.CENTER;
    hdr_st.padding = { 8.0, 8.0, 4.0, 4.0 };
    hdr_st.main_gap = 6.0;
    int hdr = g_tree.add_node(root, hdr_st);
    for (uint i = 0; i < 5; i++) {
        FlexStyle bs = types::default_style();
        bs.width = 40.0 + (double)(splitmix64(&rng) % 60);
        bs.height = 24.0 + (double)(splitmix64(&rng) % 12);
        if (i == 2) {
            bs.flex_grow = 1.0;
            bs.min_width = 60.0;
        }
        g_tree.add_node(hdr, bs);
    }

    // Main split body (row-wrap on narrow viewports)
    FlexStyle body_st = types::default_style();
    body_st.direction = FlexDirection.ROW;
    body_st.wrap = FlexWrap.WRAP;
    body_st.flex_grow = 1.0;
    body_st.main_gap = 10.0;
    body_st.cross_gap = 10.0;
    body_st.align_content = Align.FLEX_START;
    int body = g_tree.add_node(root, body_st);

    // Sidebar
    FlexStyle side_st = types::default_style();
    side_st.direction = FlexDirection.COLUMN;
    side_st.flex_basis = 180.0;
    side_st.flex_grow = 1.0;
    side_st.flex_shrink = 1.0;
    side_st.min_width = 140.0;
    side_st.max_width = 240.0;
    side_st.main_gap = 4.0;
    side_st.padding = { 6.0, 6.0, 6.0, 6.0 };
    int side = g_tree.add_node(body, side_st);
    for (uint i = 0; i < 8; i++) {
        FlexStyle nav = types::default_style();
        nav.height = 22.0 + (double)(splitmix64(&rng) % 10);
        g_tree.add_node(side, nav);
    }

    // Card grid container
    FlexStyle grid_st = types::default_style();
    grid_st.direction = FlexDirection.ROW;
    grid_st.wrap = (splitmix64(&rng) & 1) == 0 ? FlexWrap.WRAP : FlexWrap.WRAP_REVERSE;
    grid_st.flex_basis = 360.0;
    grid_st.flex_grow = 4.0;
    grid_st.min_width = 260.0;
    grid_st.main_gap = 8.0;
    grid_st.cross_gap = 8.0;
    grid_st.justify_content = (JustifyContent)(char)(splitmix64(&rng) % 6);
    grid_st.align_items = Align.STRETCH;
    int grid = g_tree.add_node(body, grid_st);

    for (uint c = 0; c < 18; c++) {
        FlexStyle card_st = types::default_style();
        card_st.direction = FlexDirection.COLUMN;
        card_st.flex_basis = 90.0 + (double)(splitmix64(&rng) % 70);
        card_st.flex_grow = (double)(splitmix64(&rng) % 3);
        card_st.flex_shrink = 1.0;
        card_st.min_width = 72.0;
        card_st.max_width = 220.0;
        card_st.padding = { 6.0, 6.0, 6.0, 6.0 };
        card_st.main_gap = 4.0;
        int card = g_tree.add_node(grid, card_st);

        FlexStyle img_st = types::default_style();
        img_st.height = 36.0 + (double)(splitmix64(&rng) % 24);
        g_tree.add_node(card, img_st);

        FlexStyle meta_row = types::default_style();
        meta_row.direction = FlexDirection.ROW;
        meta_row.justify_content = JustifyContent.SPACE_BETWEEN;
        meta_row.align_items = Align.BASELINE;
        meta_row.height = 20.0;
        int mr = g_tree.add_node(card, meta_row);

        for (uint t = 0; t < 3; t++) {
            FlexStyle tag = types::default_style();
            tag.width = 20.0 + (double)(splitmix64(&rng) % 30);
            tag.height = 12.0 + (double)(splitmix64(&rng) % 8);
            tag.baseline_offset = tag.height * 0.75;
            g_tree.add_node(mr, tag);
        }
    }

    // Footer (row-reverse)
    FlexStyle ftr_st = types::default_style();
    ftr_st.direction = FlexDirection.ROW_REVERSE;
    ftr_st.height = 32.0;
    ftr_st.justify_content = JustifyContent.SPACE_EVENLY;
    ftr_st.align_items = Align.CENTER;
    int ftr = g_tree.add_node(root, ftr_st);
    for (uint i = 0; i < 4; i++) {
        FlexStyle fb = types::default_style();
        fb.width = 50.0 + (double)(splitmix64(&rng) % 40);
        fb.height = 20.0;
        g_tree.add_node(ftr, fb);
    }

    ulong h = flex::solve_flexbox(&g_tree, root, vw, vh);
    for (uint i = 0; i < g_tree.count; i++) {
        FlexLayout* l = &g_tree.nodes[i].layout;
        ulong qx = (ulong)(long)(l.x * 64.0);
        ulong qy = (ulong)(long)(l.y * 64.0);
        ulong qw = (ulong)(long)(l.width * 64.0);
        ulong qh = (ulong)(long)(l.height * 64.0);
        h = fnv1a64_u64(h, (qx << 48) ^ (qy << 32) ^ (qw << 16) ^ qh);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;
    if (!verify_golden_flexbox(&checksum)) {
        return 0xDEAD0001;
    }

    double[4] viewports_w = { 320.0, 640.0, 1024.0, 1440.0 };
    double[4] viewports_h = { 640.0, 720.0, 768.0, 900.0 };

    for (uint r = 0; r < 12; r++) {
        double vw = viewports_w[r & 3];
        double vh = viewports_h[r & 3];
        ulong h = run_procedural_ui_layout(0x9e3779b97f4a7c15 ^ ((ulong)r * 0xbf58476d1ce4e5b9), vw, vh);
        checksum = fnv1a64_u64(checksum, h);
    }

    return checksum;
}

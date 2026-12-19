#![no_std]

extern crate alloc;

mod alloc_arena;
mod engine;
mod layout_cache;
mod style;

use core::panic::PanicInfo;
use glam::Vec4;

use alloc_arena::reset_heap;
use engine::YogaTree;
use style::{AlignItems, Dimension, FlexDirection, FlexWrap, JustifyContent, NodeFlags, Style};

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    loop {}
}

#[allow(dead_code)]
struct UiHandles {
    root: usize,
    badge_text: usize,
    sidebar: usize,
    header_title: usize,
    card_grid: usize,
    target_card_label: usize,
    inspector_row_label: usize,
}

fn build_ui_tree(tree: &mut YogaTree) -> UiHandles {
    // Root app shell (1280 x 800 Column)
    let root = tree.add_node(
        Style {
            flex_direction: FlexDirection::Column,
            width: Dimension::Points(1280.0),
            height: Dimension::Points(800.0),
            padding: Vec4::splat(8.0),
            gap_main: 8.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );

    // 1. Header Toolbar (Row with AlignItems::Baseline!)
    let header = tree.add_node(
        Style {
            flex_direction: FlexDirection::Row,
            align_items: AlignItems::Baseline,
            justify_content: JustifyContent::SpaceBetween,
            height: Dimension::Points(56.0),
            padding: Vec4::new(8.0, 16.0, 8.0, 16.0),
            border: Vec4::splat(1.0),
            gap_main: 12.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(root, header);

    let header_left = tree.add_node(
        Style {
            flex_direction: FlexDirection::Row,
            align_items: AlignItems::Baseline,
            gap_main: 10.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(header, header_left);

    let icon = tree.add_node(
        Style {
            width: Dimension::Points(24.0),
            height: Dimension::Points(24.0),
            explicit_baseline: 20.0,
            ..Style::default()
        },
        NodeFlags::BASELINE_EXPLICIT,
    );
    let header_title = tree.add_node(
        Style {
            intrinsic_w: 185.0,
            intrinsic_h: 28.0,
            explicit_baseline: 22.0,
            ..Style::default()
        },
        NodeFlags::IS_TEXT_LEAF | NodeFlags::BASELINE_EXPLICIT,
    );
    let badge_text = tree.add_node(
        Style {
            padding: Vec4::new(2.0, 8.0, 2.0, 8.0),
            intrinsic_w: 44.0,
            intrinsic_h: 16.0,
            explicit_baseline: 13.0,
            ..Style::default()
        },
        NodeFlags::IS_TEXT_LEAF | NodeFlags::BASELINE_EXPLICIT,
    );
    tree.add_child(header_left, icon);
    tree.add_child(header_left, header_title);
    tree.add_child(header_left, badge_text);

    let header_actions = tree.add_node(
        Style {
            flex_direction: FlexDirection::Row,
            align_items: AlignItems::Baseline,
            gap_main: 8.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(header, header_actions);
    for i in 0..4 {
        let btn = tree.add_node(
            Style {
                padding: Vec4::new(6.0, 12.0, 6.0, 12.0),
                intrinsic_w: 64.0 + (i as f32) * 10.0,
                intrinsic_h: 20.0,
                explicit_baseline: 21.0,
                ..Style::default()
            },
            NodeFlags::IS_TEXT_LEAF | NodeFlags::BASELINE_EXPLICIT,
        );
        tree.add_child(header_actions, btn);
    }

    // 2. Body Split (Row: Sidebar + Main + Inspector)
    let body = tree.add_node(
        Style {
            flex_direction: FlexDirection::Row,
            flex_grow: 1.0,
            gap_main: 8.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(root, body);

    // Sidebar (240px width, 6 collapsible nav groups x 5 items = 36 nodes)
    let sidebar = tree.add_node(
        Style {
            flex_direction: FlexDirection::Column,
            width: Dimension::Points(240.0),
            min_width: Some(180.0),
            max_width: Some(360.0),
            padding: Vec4::splat(8.0),
            border: Vec4::splat(1.0),
            gap_main: 8.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(body, sidebar);

    for g in 0..6 {
        let grp = tree.add_node(
            Style {
                flex_direction: FlexDirection::Column,
                padding: Vec4::splat(4.0),
                gap_main: 4.0,
                ..Style::default()
            },
            NodeFlags::empty(),
        );
        tree.add_child(sidebar, grp);
        let grp_hdr = tree.add_node(
            Style {
                intrinsic_w: 160.0,
                intrinsic_h: 18.0,
                ..Style::default()
            },
            NodeFlags::IS_TEXT_LEAF,
        );
        tree.add_child(grp, grp_hdr);
        for item_i in 0..5 {
            let row = tree.add_node(
                Style {
                    flex_direction: FlexDirection::Row,
                    align_items: AlignItems::Center,
                    justify_content: JustifyContent::SpaceBetween,
                    padding: Vec4::new(3.0, 6.0, 3.0, 6.0),
                    gap_main: 6.0,
                    ..Style::default()
                },
                NodeFlags::empty(),
            );
            tree.add_child(grp, row);
            let lbl = tree.add_node(
                Style {
                    flex_grow: 1.0,
                    intrinsic_w: 90.0 + ((g * 7 + item_i * 11) % 50) as f32,
                    intrinsic_h: 16.0,
                    ..Style::default()
                },
                NodeFlags::IS_TEXT_LEAF,
            );
            let pill = tree.add_node(
                Style {
                    width: Dimension::Points(28.0),
                    height: Dimension::Points(16.0),
                    ..Style::default()
                },
                NodeFlags::empty(),
            );
            tree.add_child(row, lbl);
            tree.add_child(row, pill);
        }
    }

    // Main Content Dashboard (FlexGrow 1, wrapping flex card grid)
    let main_pane = tree.add_node(
        Style {
            flex_direction: FlexDirection::Column,
            flex_grow: 1.0,
            padding: Vec4::splat(8.0),
            gap_main: 10.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(body, main_pane);

    let card_grid = tree.add_node(
        Style {
            flex_direction: FlexDirection::Row,
            flex_wrap: FlexWrap::Wrap,
            align_items: AlignItems::FlexStart,
            gap_main: 10.0,
            gap_cross: 10.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(main_pane, card_grid);

    let mut target_card_label = 0usize;
    for c in 0..16 {
        let card = tree.add_node(
            Style {
                flex_direction: FlexDirection::Column,
                width: Dimension::Points(165.0),
                padding: Vec4::splat(10.0),
                border: Vec4::splat(1.0),
                gap_main: 6.0,
                ..Style::default()
            },
            NodeFlags::empty(),
        );
        tree.add_child(card_grid, card);

        let card_top = tree.add_node(
            Style {
                flex_direction: FlexDirection::Row,
                align_items: AlignItems::Baseline,
                justify_content: JustifyContent::SpaceBetween,
                gap_main: 6.0,
                ..Style::default()
            },
            NodeFlags::empty(),
        );
        tree.add_child(card, card_top);

        let title = tree.add_node(
            Style {
                flex_shrink: 1.0,
                intrinsic_w: 85.0 + ((c * 13) % 45) as f32,
                intrinsic_h: 18.0,
                explicit_baseline: 15.0,
                ..Style::default()
            },
            NodeFlags::IS_TEXT_LEAF | NodeFlags::BASELINE_EXPLICIT,
        );
        let metric = tree.add_node(
            Style {
                intrinsic_w: 36.0,
                intrinsic_h: 22.0,
                explicit_baseline: 18.0,
                ..Style::default()
            },
            NodeFlags::IS_TEXT_LEAF | NodeFlags::BASELINE_EXPLICIT,
        );
        tree.add_child(card_top, title);
        tree.add_child(card_top, metric);
        if c == 5 {
            target_card_label = title;
        }

        let body_txt = tree.add_node(
            Style {
                intrinsic_w: 180.0 + ((c * 29) % 140) as f32,
                intrinsic_h: 14.0,
                ..Style::default()
            },
            NodeFlags::IS_TEXT_LEAF,
        );
        tree.add_child(card, body_txt);

        let footer = tree.add_node(
            Style {
                flex_direction: FlexDirection::Row,
                justify_content: JustifyContent::FlexEnd,
                gap_main: 4.0,
                ..Style::default()
            },
            NodeFlags::empty(),
        );
        tree.add_child(card, footer);
        for b in 0..2 {
            let tag = tree.add_node(
                Style {
                    width: Dimension::Points(34.0 + (b as f32) * 12.0),
                    height: Dimension::Points(18.0),
                    ..Style::default()
                },
                NodeFlags::empty(),
            );
            tree.add_child(footer, tag);
        }
    }

    // Inspector Panel (260px width, baseline-aligned form rows)
    let inspector = tree.add_node(
        Style {
            flex_direction: FlexDirection::Column,
            width: Dimension::Points(260.0),
            padding: Vec4::splat(10.0),
            border: Vec4::splat(1.0),
            gap_main: 8.0,
            ..Style::default()
        },
        NodeFlags::empty(),
    );
    tree.add_child(body, inspector);

    let mut inspector_row_label = 0usize;
    for r in 0..14 {
        let frow = tree.add_node(
            Style {
                flex_direction: FlexDirection::Row,
                align_items: AlignItems::Baseline,
                gap_main: 8.0,
                ..Style::default()
            },
            NodeFlags::empty(),
        );
        tree.add_child(inspector, frow);
        let lbl = tree.add_node(
            Style {
                width: Dimension::Points(88.0),
                intrinsic_w: 88.0,
                intrinsic_h: 16.0,
                explicit_baseline: 13.0,
                ..Style::default()
            },
            NodeFlags::IS_TEXT_LEAF | NodeFlags::BASELINE_EXPLICIT,
        );
        let input = tree.add_node(
            Style {
                flex_grow: 1.0,
                height: Dimension::Points(28.0),
                padding: Vec4::new(4.0, 8.0, 4.0, 8.0),
                explicit_baseline: 19.0,
                ..Style::default()
            },
            NodeFlags::BASELINE_EXPLICIT,
        );
        tree.add_child(frow, lbl);
        tree.add_child(frow, input);
        if r == 7 {
            inspector_row_label = lbl;
        }
    }

    UiHandles {
        root,
        badge_text,
        sidebar,
        header_title,
        card_grid,
        target_card_label,
        inspector_row_label,
    }
}

#[inline]
fn fnv1a_u32(mut h: u64, v: u32) -> u64 {
    h ^= (v & 0xFF) as u64;
    h = h.wrapping_mul(1099511628211);
    h ^= ((v >> 8) & 0xFF) as u64;
    h = h.wrapping_mul(1099511628211);
    h ^= ((v >> 16) & 0xFF) as u64;
    h = h.wrapping_mul(1099511628211);
    h ^= ((v >> 24) & 0xFF) as u64;
    h = h.wrapping_mul(1099511628211);
    h
}

fn hash_tree(tree: &YogaTree, mut h: u64) -> u64 {
    h = fnv1a_u32(h, tree.nodes.len() as u32);
    h = fnv1a_u32(h, tree.cache_hits);
    h = fnv1a_u32(h, tree.cache_misses);
    for n in &tree.nodes {
        let rr = n.cache.rounded_rect_simd(2.0);
        h = fnv1a_u32(h, (rr.x * 16.0) as i32 as u32);
        h = fnv1a_u32(h, (rr.y * 16.0) as i32 as u32);
        h = fnv1a_u32(h, (rr.z * 16.0) as i32 as u32);
        h = fnv1a_u32(h, (rr.w * 16.0) as i32 as u32);
        h = fnv1a_u32(h, (n.cache.computed_baseline * 16.0) as i32 as u32);
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut tree = YogaTree::new();
    let ui = build_ui_tree(&mut tree);

    let mut h: u64 = 14695981039346656037;

    // Frame 0: initial full layout (1280 x 800)
    tree.calculate_layout(ui.root, 1280.0, 800.0);
    h = hash_tree(&tree, h);

    // Frame 1: dirty only badge_text intrinsic width -> sidebar, cards, inspector skipped!
    tree.nodes[ui.badge_text].style.intrinsic_w = 78.0;
    tree.mark_dirty(ui.badge_text);
    tree.calculate_layout(ui.root, 1280.0, 800.0);
    h = hash_tree(&tree, h);

    // Frame 2: dirty header_title baseline & size -> baseline aligner recomputes header row
    tree.nodes[ui.header_title].style.intrinsic_h = 34.0;
    tree.nodes[ui.header_title].style.explicit_baseline = 27.0;
    tree.mark_dirty(ui.header_title);
    tree.calculate_layout(ui.root, 1280.0, 800.0);
    h = hash_tree(&tree, h);

    // Frame 3: widen sidebar -> reflows main card_grid wrapping while inspector/header stay cached
    tree.nodes[ui.sidebar].style.width = Dimension::Points(310.0);
    tree.mark_dirty(ui.sidebar);
    tree.calculate_layout(ui.root, 1280.0, 800.0);
    h = hash_tree(&tree, h);

    // Frame 4: mutate single card label inside card_grid
    tree.nodes[ui.target_card_label].style.intrinsic_w = 132.0;
    tree.mark_dirty(ui.target_card_label);
    tree.calculate_layout(ui.root, 1280.0, 800.0);
    h = hash_tree(&tree, h);

    // Frame 5: mutate inspector row label baseline
    tree.nodes[ui.inspector_row_label].style.explicit_baseline = 22.0;
    tree.mark_dirty(ui.inspector_row_label);
    tree.calculate_layout(ui.root, 1280.0, 800.0);
    h = hash_tree(&tree, h);

    // Frame 6: viewport resize (1024 x 720)
    tree.nodes[ui.root].style.width = Dimension::Points(1024.0);
    tree.nodes[ui.root].style.height = Dimension::Points(720.0);
    tree.mark_dirty(ui.root);
    tree.calculate_layout(ui.root, 1024.0, 720.0);
    h = hash_tree(&tree, h);

    // Verify incremental cache hits actually occurred and match a fresh clean full layout
    if tree.cache_hits == 0 {
        return 0xDEAD0001;
    }
    let inc_sum: f32 = tree.nodes.iter().map(|n| n.cache.pos.x + n.cache.pos.y + n.cache.dim.x + n.cache.dim.y).sum();
    tree.mark_dirty_all();
    tree.calculate_layout(ui.root, 1024.0, 720.0);
    let full_sum: f32 = tree.nodes.iter().map(|n| n.cache.pos.x + n.cache.pos.y + n.cache.dim.x + n.cache.dim.y).sum();
    if (inc_sum - full_sum).abs() > 1e-2 {
        return 0xDEAD0002;
    }

    h = fnv1a_u32(h, tree.layout_evals);
    h
}

use alloc::vec::Vec;
use glam::Vec2;
use smallvec::SmallVec;

use crate::layout_cache::{CachedMeasurement, LayoutCache};
use crate::style::{
    AlignItems, Dimension, FlexWrap, JustifyContent, MeasureMode, NodeFlags, Style,
};

#[allow(dead_code)]
pub struct YogaNode {
    pub id: usize,
    pub parent: Option<usize>,
    pub children: SmallVec<[usize; 8]>,
    pub style: Style,
    pub flags: NodeFlags,
    pub cache: LayoutCache,
}

impl YogaNode {
    pub fn new(id: usize, style: Style) -> Self {
        Self {
            id,
            parent: None,
            children: SmallVec::new(),
            style,
            flags: NodeFlags::DIRTY | NodeFlags::HAS_NEW_LAYOUT,
            cache: LayoutCache::default(),
        }
    }
}

pub struct YogaTree {
    pub nodes: Vec<YogaNode>,
    pub generation_counter: u32,
    pub cache_hits: u32,
    pub cache_misses: u32,
    pub layout_evals: u32,
}

impl YogaTree {
    pub fn new() -> Self {
        Self {
            nodes: Vec::with_capacity(280),
            generation_counter: 1,
            cache_hits: 0,
            cache_misses: 0,
            layout_evals: 0,
        }
    }

    pub fn add_node(&mut self, style: Style, flags: NodeFlags) -> usize {
        let id = self.nodes.len();
        let mut n = YogaNode::new(id, style);
        n.flags |= flags;
        self.nodes.push(n);
        id
    }

    pub fn add_child(&mut self, parent: usize, child: usize) {
        self.nodes[child].parent = Some(parent);
        self.nodes[parent].children.push(child);
    }

    /// Propagate dirty bit and invalidate measurement caches up to the root
    pub fn mark_dirty(&mut self, node_id: usize) {
        let mut cur = Some(node_id);
        while let Some(id) = cur {
            let n = &mut self.nodes[id];
            n.cache.invalidate();
            if n.flags.contains(NodeFlags::DIRTY) && id != node_id {
                // Ancestor already dirty, but we still invalidated its cache above? No:
                // if ancestor was already dirty, its ancestors are already dirty & invalidated.
                break;
            }
            n.flags.insert(NodeFlags::DIRTY);
            cur = n.parent;
        }
    }

    /// Mark an entire subtree dirty (used for reference equivalence check)
    pub fn mark_dirty_all(&mut self) {
        for n in &mut self.nodes {
            n.flags.insert(NodeFlags::DIRTY);
            n.cache.invalidate();
        }
    }

    pub fn calculate_layout(&mut self, root: usize, avail_w: f32, avail_h: f32) {
        self.generation_counter = self.generation_counter.wrapping_add(1);
        let w_mode = if avail_w.is_finite() { MeasureMode::Exactly } else { MeasureMode::Undefined };
        let h_mode = if avail_h.is_finite() { MeasureMode::Exactly } else { MeasureMode::Undefined };
        let dim = self.layout_node_with_cache(root, avail_w, avail_h, w_mode, h_mode, true);
        self.nodes[root].cache.pos = Vec2::ZERO;
        self.nodes[root].cache.dim = dim;
    }

    fn compute_baseline(&self, id: usize) -> f32 {
        let n = &self.nodes[id];
        if n.flags.contains(NodeFlags::BASELINE_EXPLICIT) {
            return n.style.explicit_baseline;
        }
        if n.children.is_empty() {
            return n.cache.dim.y * 0.80;
        }
        // Yoga baseline rule: first child's baseline (offset by its y position)
        let first = n.children[0];
        let child_base = self.compute_baseline(first);
        self.nodes[first].cache.pos.y + child_base
    }

    fn layout_node_with_cache(
        &mut self,
        id: usize,
        avail_w: f32,
        avail_h: f32,
        w_mode: MeasureMode,
        h_mode: MeasureMode,
        perform_layout: bool,
    ) -> Vec2 {
        let is_dirty = self.nodes[id].flags.contains(NodeFlags::DIRTY);

        if !is_dirty {
            if !perform_layout {
                if let Some(cached) = self.nodes[id].cache.lookup_measure(avail_w, avail_h, w_mode, h_mode) {
                    self.cache_hits += 1;
                    return cached;
                }
            } else if self.nodes[id].cache.last_layout.matches(avail_w, avail_h, w_mode, h_mode) {
                self.cache_hits += 1;
                return self.nodes[id].cache.dim;
            }
        }

        self.cache_misses += 1;
        self.layout_evals += 1;

        let dim = self.layout_node_impl(id, avail_w, avail_h, w_mode, h_mode, perform_layout);

        let n = &mut self.nodes[id];
        n.cache.measured_dim = dim;
        if perform_layout {
            n.cache.dim = dim;
            n.cache.last_layout = CachedMeasurement {
                avail_w,
                avail_h,
                w_mode,
                h_mode,
                computed_w: dim.x,
                computed_h: dim.y,
                valid: true,
            };
            n.cache.generation_stamp = self.generation_counter;
            n.flags.remove(NodeFlags::DIRTY);
            n.flags.insert(NodeFlags::HAS_NEW_LAYOUT);
        } else {
            n.cache.store_measure(avail_w, avail_h, w_mode, h_mode, dim.x, dim.y);
        }
        dim
    }

    fn layout_node_impl(
        &mut self,
        id: usize,
        avail_w: f32,
        avail_h: f32,
        w_mode: MeasureMode,
        h_mode: MeasureMode,
        perform_layout: bool,
    ) -> Vec2 {
        let style = self.nodes[id].style;
        let child_ids: SmallVec<[usize; 16]> = self.nodes[id].children.iter().copied().collect();

        let explicit_w = style.width.resolve(avail_w).or_else(|| {
            if w_mode == MeasureMode::Exactly { Some(avail_w) } else { None }
        });
        let explicit_h = style.height.resolve(avail_h).or_else(|| {
            if h_mode == MeasureMode::Exactly { Some(avail_h) } else { None }
        });

        // Leaf / text-measured node
        if child_ids.is_empty() {
            let mut w = explicit_w.unwrap_or_else(|| {
                let nat = style.intrinsic_w + style.padding.y + style.padding.w + style.border.y + style.border.w;
                if w_mode == MeasureMode::AtMost { nat.min(avail_w) } else { nat }
            });
            let mut h = explicit_h.unwrap_or_else(|| {
                let mut nat = style.intrinsic_h + style.padding.x + style.padding.z + style.border.x + style.border.z;
                // Text wrapping height estimate when constrained narrower than intrinsic_w
                if self.nodes[id].flags.contains(NodeFlags::IS_TEXT_LEAF) && style.intrinsic_w > 0.0 {
                    let inner_w = (w - (style.padding.y + style.padding.w + style.border.y + style.border.w)).max(16.0);
                    if inner_w < style.intrinsic_w {
                        let lines = Vec2::new(style.intrinsic_w / inner_w, 0.0).ceil().x.max(1.0);
                        nat = lines * style.intrinsic_h + style.padding.x + style.padding.z + style.border.x + style.border.z;
                    }
                }
                if h_mode == MeasureMode::AtMost { nat.min(avail_h) } else { nat }
            });
            w = style.clamp_w(w);
            h = style.clamp_h(h);
            return Vec2::new(w, h);
        }

        let is_row = style.is_row();
        let main_edges = style.main_edges();
        let cross_edges = style.cross_edges();

        let owner_main = if is_row { explicit_w } else { explicit_h };
        let owner_cross = if is_row { explicit_h } else { explicit_w };

        let avail_main = owner_main.map(|v| (v - main_edges).max(0.0)).unwrap_or_else(|| {
            let am = if is_row { avail_w } else { avail_h };
            if am.is_finite() { (am - main_edges).max(0.0) } else { f32::INFINITY }
        });
        let avail_cross = owner_cross.map(|v| (v - cross_edges).max(0.0)).unwrap_or_else(|| {
            let ac = if is_row { avail_h } else { avail_w };
            if ac.is_finite() { (ac - cross_edges).max(0.0) } else { f32::INFINITY }
        });

        // Step 1: Collect child hypothetical main & cross sizes
        struct Item {
            id: usize,
            basis: f32,
            main_sz: f32,
            cross_sz: f32,
            grow: f32,
            shrink: f32,
            frozen: bool,
            margin_main_start: f32,
            margin_main_end: f32,
            margin_cross_start: f32,
            margin_cross_end: f32,
            baseline: f32,
        }

        let mut items: SmallVec<[Item; 16]> = SmallVec::with_capacity(child_ids.len());
        for &cid in &child_ids {
            let cs = self.nodes[cid].style;
            let (m_ms, m_me, m_cs, m_ce) = if is_row {
                (cs.margin.w, cs.margin.y, cs.margin.x, cs.margin.z)
            } else {
                (cs.margin.x, cs.margin.z, cs.margin.w, cs.margin.y)
            };

            let child_dim_main = if is_row { cs.width } else { cs.height };
            let child_dim_cross = if is_row { cs.height } else { cs.width };

            let basis_opt = cs.flex_basis.resolve(avail_main).or_else(|| child_dim_main.resolve(avail_main));
            let cross_opt = child_dim_cross.resolve(avail_cross);

            let child_aw = if is_row {
                basis_opt.unwrap_or(avail_main)
            } else {
                cross_opt.unwrap_or(avail_cross)
            };
            let child_ah = if is_row {
                cross_opt.unwrap_or(avail_cross)
            } else {
                basis_opt.unwrap_or(avail_main)
            };

            let cwm = if is_row {
                if basis_opt.is_some() { MeasureMode::Exactly }
                else if child_aw.is_finite() { MeasureMode::AtMost }
                else { MeasureMode::Undefined }
            } else {
                if cross_opt.is_some() { MeasureMode::Exactly }
                else if child_aw.is_finite() { MeasureMode::AtMost }
                else { MeasureMode::Undefined }
            };
            let chm = if is_row {
                if cross_opt.is_some() { MeasureMode::Exactly }
                else if child_ah.is_finite() { MeasureMode::AtMost }
                else { MeasureMode::Undefined }
            } else {
                if basis_opt.is_some() { MeasureMode::Exactly }
                else if child_ah.is_finite() { MeasureMode::AtMost }
                else { MeasureMode::Undefined }
            };

            let measured = self.layout_node_with_cache(cid, child_aw, child_ah, cwm, chm, false);
            let basis = basis_opt.unwrap_or(if is_row { measured.x } else { measured.y });
            let cross_sz = cross_opt.unwrap_or(if is_row { measured.y } else { measured.x });

            items.push(Item {
                id: cid,
                basis,
                main_sz: basis,
                cross_sz,
                grow: cs.flex_grow,
                shrink: cs.flex_shrink,
                frozen: false,
                margin_main_start: m_ms,
                margin_main_end: m_me,
                margin_cross_start: m_cs,
                margin_cross_end: m_ce,
                baseline: 0.0,
            });
        }

        // Step 2: Partition items into flex lines
        struct FlexLine {
            start: usize,
            end: usize,
            cross_size: f32,
            max_ascent: f32,
        }
        let mut lines: SmallVec<[FlexLine; 8]> = SmallVec::new();
        if style.flex_wrap == FlexWrap::Wrap && avail_main.is_finite() {
            let mut l_start = 0usize;
            let mut line_main = 0.0f32;
            for idx in 0..items.len() {
                let outer = items[idx].basis + items[idx].margin_main_start + items[idx].margin_main_end;
                let gap = if idx > l_start { style.gap_main } else { 0.0 };
                if idx > l_start && line_main + gap + outer > avail_main + 1e-3 {
                    lines.push(FlexLine { start: l_start, end: idx, cross_size: 0.0, max_ascent: 0.0 });
                    l_start = idx;
                    line_main = outer;
                } else {
                    line_main += gap + outer;
                }
            }
            if l_start < items.len() {
                lines.push(FlexLine { start: l_start, end: items.len(), cross_size: 0.0, max_ascent: 0.0 });
            }
        } else {
            lines.push(FlexLine { start: 0, end: items.len(), cross_size: 0.0, max_ascent: 0.0 });
        }

        let mut max_line_main = 0.0f32;
        let mut total_cross = 0.0f32;

        // Step 3: Solve flexible lengths & cross sizes per line
        for li in 0..lines.len() {
            let l_start = lines[li].start;
            let l_end = lines[li].end;
            let count = l_end - l_start;
            let gaps = if count > 1 { (count - 1) as f32 * style.gap_main } else { 0.0 };

            let mut used_basis = gaps;
            for it in &items[l_start..l_end] {
                used_basis += it.basis + it.margin_main_start + it.margin_main_end;
            }

            if avail_main.is_finite() {
                let free = avail_main - used_basis;
                let growing = free > 0.0;
                for it in &mut items[l_start..l_end] {
                    it.frozen = if growing { it.grow <= 0.0 } else { it.shrink <= 0.0 };
                    it.main_sz = it.basis;
                }

                // Iterative freeze loop for min/max clamping
                for _ in 0..4 {
                    let mut rem_free = avail_main - gaps;
                    let mut total_factor = 0.0f32;
                    for it in &items[l_start..l_end] {
                        rem_free -= it.margin_main_start + it.margin_main_end;
                        if it.frozen {
                            rem_free -= it.main_sz;
                        } else {
                            rem_free -= it.basis;
                            total_factor += if growing { it.grow } else { it.shrink * it.basis.max(1.0) };
                        }
                    }
                    if total_factor <= 1e-6 || rem_free.abs() <= 1e-4 {
                        break;
                    }
                    let mut any_clamped = false;
                    for it in &mut items[l_start..l_end] {
                        if it.frozen { continue; }
                        let share = if growing {
                            rem_free * (it.grow / total_factor)
                        } else {
                            rem_free * ((it.shrink * it.basis.max(1.0)) / total_factor)
                        };
                        let raw = (it.basis + share).max(0.0);
                        let cs = self.nodes[it.id].style;
                        let clamped = if is_row { cs.clamp_w(raw) } else { cs.clamp_h(raw) };
                        if (clamped - raw).abs() > 1e-4 {
                            it.frozen = true;
                            any_clamped = true;
                        }
                        it.main_sz = clamped;
                    }
                    if !any_clamped { break; }
                }
            }

            // Remeasure / finalize cross size when main size changed or when performing layout
            let mut line_main = gaps;
            let mut line_cross = 0.0f32;
            let mut max_ascent = 0.0f32;
            let mut max_descent = 0.0f32;

            for it in &mut items[l_start..l_end] {
                let cs = self.nodes[it.id].style;
                let (cw, ch, cwm, chm) = if is_row {
                    let h_opt = cs.height.resolve(avail_cross);
                    let ah = h_opt.unwrap_or(avail_cross);
                    let hm = if h_opt.is_some() { MeasureMode::Exactly }
                             else if ah.is_finite() { MeasureMode::AtMost }
                             else { MeasureMode::Undefined };
                    (it.main_sz, ah, MeasureMode::Exactly, hm)
                } else {
                    let w_opt = cs.width.resolve(avail_cross);
                    let aw = w_opt.unwrap_or(avail_cross);
                    let wm = if w_opt.is_some() { MeasureMode::Exactly }
                             else if aw.is_finite() { MeasureMode::AtMost }
                             else { MeasureMode::Undefined };
                    (aw, it.main_sz, wm, MeasureMode::Exactly)
                };

                let m = self.layout_node_with_cache(it.id, cw, ch, cwm, chm, perform_layout);
                it.cross_sz = if is_row { m.y } else { m.x };
                if perform_layout {
                    self.nodes[it.id].cache.dim = m;
                }

                line_main += it.main_sz + it.margin_main_start + it.margin_main_end;

                if is_row && style.align_items == AlignItems::Baseline {
                    let base = self.compute_baseline(it.id);
                    it.baseline = base;
                    self.nodes[it.id].cache.computed_baseline = base;
                    let ascent = it.margin_cross_start + base;
                    let descent = (it.cross_sz - base) + it.margin_cross_end;
                    if ascent > max_ascent { max_ascent = ascent; }
                    if descent > max_descent { max_descent = descent; }
                } else {
                    let outer_c = it.cross_sz + it.margin_cross_start + it.margin_cross_end;
                    if outer_c > line_cross { line_cross = outer_c; }
                }
            }

            if is_row && style.align_items == AlignItems::Baseline {
                line_cross = max_ascent + max_descent;
                lines[li].max_ascent = max_ascent;
            }
            lines[li].cross_size = line_cross;
            if line_main > max_line_main { max_line_main = line_main; }
            total_cross += line_cross;
            if li > 0 { total_cross += style.gap_cross; }
        }

        let resolved_main = owner_main.unwrap_or(max_line_main);
        let resolved_cross = owner_cross.unwrap_or(total_cross);

        // Stretch single-line cross size to container's resolved cross
        if lines.len() == 1 && owner_cross.is_some() {
            lines[0].cross_size = resolved_cross.max(lines[0].cross_size);
        }

        // Step 4: Position all children when perform_layout == true
        if perform_layout {
            let mut cross_cursor = style.cross_start();
            for li in 0..lines.len() {
                let l_start = lines[li].start;
                let l_end = lines[li].end;
                let count = l_end - l_start;
                let gaps = if count > 1 { (count - 1) as f32 * style.gap_main } else { 0.0 };

                let mut used_main = gaps;
                for it in &items[l_start..l_end] {
                    used_main += it.main_sz + it.margin_main_start + it.margin_main_end;
                }
                let free_main = (resolved_main - used_main).max(0.0);

                let (lead, between) = match style.justify_content {
                    JustifyContent::FlexStart => (0.0, 0.0),
                    JustifyContent::Center => (free_main * 0.5, 0.0),
                    JustifyContent::FlexEnd => (free_main, 0.0),
                    JustifyContent::SpaceBetween => {
                        if count > 1 { (0.0, free_main / ((count - 1) as f32)) } else { (0.0, 0.0) }
                    }
                    JustifyContent::SpaceAround => {
                        let step = free_main / (count as f32);
                        (step * 0.5, step)
                    }
                };

                let mut main_cursor = style.main_start() + lead;
                let line_cross = lines[li].cross_size;
                let line_ascent = lines[li].max_ascent;

                for (local_i, it) in items[l_start..l_end].iter().enumerate() {
                    if local_i > 0 {
                        main_cursor += style.gap_main + between;
                    }
                    main_cursor += it.margin_main_start;

                    let mut final_cross_sz = it.cross_sz;
                    let cross_off = match style.align_items {
                        AlignItems::Stretch => {
                            let child_cross_auto = if is_row {
                                matches!(self.nodes[it.id].style.height, Dimension::Auto)
                            } else {
                                matches!(self.nodes[it.id].style.width, Dimension::Auto)
                            };
                            if child_cross_auto {
                                final_cross_sz = (line_cross - it.margin_cross_start - it.margin_cross_end).max(0.0);
                            }
                            it.margin_cross_start
                        }
                        AlignItems::FlexStart => it.margin_cross_start,
                        AlignItems::Center => {
                            let rem = (line_cross - it.cross_sz - it.margin_cross_start - it.margin_cross_end).max(0.0);
                            it.margin_cross_start + rem * 0.5
                        }
                        AlignItems::FlexEnd => {
                            (line_cross - it.cross_sz - it.margin_cross_end).max(it.margin_cross_start)
                        }
                        AlignItems::Baseline => {
                            if is_row {
                                (line_ascent - it.baseline).max(it.margin_cross_start)
                            } else {
                                it.margin_cross_start
                            }
                        }
                    };

                    let (px, py, dw, dh) = if is_row {
                        (main_cursor, cross_cursor + cross_off, it.main_sz, final_cross_sz)
                    } else {
                        (cross_cursor + cross_off, main_cursor, final_cross_sz, it.main_sz)
                    };

                    // If stretch changed child's cross dimension, re-commit child subtree layout with stretched size
                    if (final_cross_sz - it.cross_sz).abs() > 0.5 {
                        let new_dim = self.layout_node_with_cache(
                            it.id, dw, dh, MeasureMode::Exactly, MeasureMode::Exactly, true
                        );
                        self.nodes[it.id].cache.dim = new_dim;
                    } else {
                        self.nodes[it.id].cache.dim = Vec2::new(dw, dh);
                    }
                    self.nodes[it.id].cache.pos = Vec2::new(px, py);

                    main_cursor += it.main_sz + it.margin_main_end;
                }

                cross_cursor += line_cross + style.gap_cross;
            }
        }

        let final_w = style.clamp_w(if is_row { resolved_main + main_edges } else { resolved_cross + cross_edges });
        let final_h = style.clamp_h(if is_row { resolved_cross + cross_edges } else { resolved_main + main_edges });
        Vec2::new(final_w, final_h)
    }
}

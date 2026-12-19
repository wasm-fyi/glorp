module flex;

import types;
import tree;

fn double fmin2(double a, double b) @inline {
    return a < b ? a : b;
}

fn double fmax2(double a, double b) @inline {
    return a > b ? a : b;
}

fn double clamp_val(double v, double lo, double hi) @inline {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

fn double fabs2(double v) @inline {
    return v < 0.0 ? -v : v;
}

fn bool is_row(FlexDirection d) @inline {
    return d == FlexDirection.ROW || d == FlexDirection.ROW_REVERSE;
}

fn bool is_reverse(FlexDirection d) @inline {
    return d == FlexDirection.ROW_REVERSE || d == FlexDirection.COLUMN_REVERSE;
}

struct SolverScratch {
    FlexItemWork[types::MAX_NODES * 2] item_pool;
    uint item_top;
    FlexLine[types::MAX_LINES * 2] line_pool;
    uint line_top;
    ulong line_metrics_hash;
}

SolverScratch g_scratch;

fn void layout_node_internal(FlexTree* tr, SolverScratch* scratch, int node_idx,
                             double avail_w, double avail_h,
                             bool force_w, bool force_h) {
    FlexNode* node = &tr.nodes[node_idx];
    FlexStyle* st = &node.style;

    bool row = is_row(st.direction);
    bool rev = is_reverse(st.direction);

    double pad_w = st.padding.left + st.padding.right;
    double pad_h = st.padding.top + st.padding.bottom;

    double box_w = force_w ? avail_w : (st.width >= 0.0 ? st.width : avail_w);
    double box_h = force_h ? avail_h : (st.height >= 0.0 ? st.height : avail_h);

    bool w_auto = !force_w && st.width < 0.0 && avail_w >= types::UNBOUNDED * 0.5;
    bool h_auto = !force_h && st.height < 0.0 && avail_h >= types::UNBOUNDED * 0.5;

    if (!w_auto) box_w = clamp_val(box_w, st.min_width, st.max_width);
    if (!h_auto) box_h = clamp_val(box_h, st.min_height, st.max_height);

    // Leaf node fast path
    if (node.child_count == 0) {
        double fw = w_auto ? clamp_val(pad_w, st.min_width, st.max_width) : box_w;
        double fh = h_auto ? clamp_val(pad_h, st.min_height, st.max_height) : box_h;
        node.layout.width = fw;
        node.layout.height = fh;
        node.layout.content_width = fmax2(0.0, fw - pad_w);
        node.layout.content_height = fmax2(0.0, fh - pad_h);
        node.layout.line_count = 0;
        return;
    }

    double inner_w = w_auto ? types::UNBOUNDED : fmax2(0.0, box_w - pad_w);
    double inner_h = h_auto ? types::UNBOUNDED : fmax2(0.0, box_h - pad_h);

    double main_avail = row ? inner_w : inner_h;
    double cross_avail = row ? inner_h : inner_w;
    bool main_definite = row ? !w_auto : !h_auto;
    bool cross_definite = row ? !h_auto : !w_auto;

    // Allocate slice from global scratch arena (popped before return)
    uint saved_item_top = scratch.item_top;
    uint saved_line_top = scratch.line_top;
    uint pool_cap = types::MAX_NODES * 2;
    FlexItemWork* local_items = &scratch.item_pool[saved_item_top];
    uint n_items = 0;
    int child = node.first_child;
    while (child >= 0 && saved_item_top + n_items < pool_cap) {
        FlexNode* cn = &tr.nodes[child];
        FlexStyle* cst = &cn.style;
        FlexItemWork* it = &local_items[n_items];
        it.node_idx = child;

        if (row) {
            it.main_margin_before = cst.margin.left;
            it.main_margin_after = cst.margin.right;
            it.cross_margin_before = cst.margin.top;
            it.cross_margin_after = cst.margin.bottom;
            it.min_main = cst.min_width;
            it.max_main = cst.max_width;
        } else {
            it.main_margin_before = cst.margin.top;
            it.main_margin_after = cst.margin.bottom;
            it.cross_margin_before = cst.margin.left;
            it.cross_margin_after = cst.margin.right;
            it.min_main = cst.min_height;
            it.max_main = cst.max_height;
        }

        it.flex_grow = cst.flex_grow;
        it.flex_shrink = cst.flex_shrink;
        n_items++;
        child = cn.next_sibling;
    }
    scratch.item_top = saved_item_top + n_items;

    for (uint i = 0; i < n_items; i++) {
        FlexItemWork* it = &local_items[i];
        FlexNode* cn = &tr.nodes[it.node_idx];
        FlexStyle* cst = &cn.style;

        // Determine flex base size
        double basis = types::AUTO_SIZE;
        if (cst.flex_basis_pct > 0.0 && main_definite) {
            basis = main_avail * cst.flex_basis_pct;
        } else if (cst.flex_basis >= 0.0) {
            basis = cst.flex_basis;
        } else {
            double explicit_main = row ? cst.width : cst.height;
            if (explicit_main >= 0.0) {
                basis = explicit_main;
            } else {
                // Measure intrinsic content size by laying out child unconstrained on main
                double cw = row ? types::UNBOUNDED : (cross_definite ? fmax2(0.0, cross_avail - it.cross_margin_before - it.cross_margin_after) : types::UNBOUNDED);
                double ch = row ? (cross_definite ? fmax2(0.0, cross_avail - it.cross_margin_before - it.cross_margin_after) : types::UNBOUNDED) : types::UNBOUNDED;
                layout_node_internal(tr, scratch, it.node_idx, cw, ch, false, false);
                basis = row ? cn.layout.width : cn.layout.height;
            }
        }

        it.flex_base_size = basis;
        it.hypothetical_main_size = clamp_val(basis, it.min_main, it.max_main);
        it.target_main_size = it.hypothetical_main_size;
        it.outer_main_size = it.hypothetical_main_size + it.main_margin_before + it.main_margin_after;
        it.frozen = false;
        it.violation_min = false;
        it.violation_max = false;
        it.cross_size = 0.0;
        it.main_pos = 0.0;
        it.cross_pos = 0.0;
    }

    // Break items into flex lines
    uint line_cap = types::MAX_LINES * 2;
    FlexLine* local_lines = &scratch.line_pool[saved_line_top];
    uint n_lines = 0;
    bool can_wrap = (st.wrap != FlexWrap.NOWRAP) && main_definite;

    uint line_start = 0;
    while (line_start < n_items && saved_line_top + n_lines < line_cap) {
        double sum_outer = 0.0;
        uint count = 0;
        uint idx = line_start;
        while (idx < n_items) {
            double item_outer = local_items[idx].outer_main_size;
            double gap = (count > 0) ? st.main_gap : 0.0;
            if (can_wrap && count > 0 && (sum_outer + gap + item_outer > main_avail + 1e-6)) {
                break;
            }
            sum_outer += gap + item_outer;
            count++;
            idx++;
        }
        if (count == 0) {
            count = 1;
            sum_outer = local_items[line_start].outer_main_size;
        }
        local_lines[n_lines].start_idx = line_start;
        local_lines[n_lines].count = count;
        local_lines[n_lines].main_size = sum_outer;
        local_lines[n_lines].cross_size = 0.0;
        local_lines[n_lines].max_ascent = 0.0;
        local_lines[n_lines].cross_offset = 0.0;
        local_lines[n_lines].used_free_space = 0.0;
        n_lines++;
        line_start += count;
    }
    scratch.line_top = saved_line_top + n_lines;

    // Resolve flexible lengths per line (W3C CSS Flexbox §9.7)
    for (uint li = 0; li < n_lines; li++) {
        FlexLine* ln = &local_lines[li];
        uint s = ln.start_idx;
        uint c = ln.count;
        double gaps = (c > 1) ? st.main_gap * (double)(c - 1) : 0.0;

        double used_hyp = gaps;
        for (uint k = 0; k < c; k++) {
            used_hyp += local_items[s + k].outer_main_size;
        }

        double initial_free = main_definite ? (main_avail - used_hyp) : 0.0;
        bool growing = initial_free > 0.0;

        // Freeze inflexible items
        for (uint k = 0; k < c; k++) {
            FlexItemWork* it = &local_items[s + k];
            double factor = growing ? it.flex_grow : it.flex_shrink;
            bool freeze_viol = (growing && it.flex_base_size > it.hypothetical_main_size) ||
                               (!growing && it.flex_base_size < it.hypothetical_main_size);
            if (!main_definite || factor <= 0.0 || freeze_viol) {
                it.target_main_size = it.hypothetical_main_size;
                it.frozen = true;
            } else {
                it.target_main_size = it.flex_base_size;
                it.frozen = false;
            }
        }

        // Compute initial free space from target/frozen sizes
        double fixed_sum = gaps;
        for (uint k = 0; k < c; k++) {
            FlexItemWork* it = &local_items[s + k];
            fixed_sum += it.main_margin_before + it.main_margin_after;
            fixed_sum += it.frozen ? it.target_main_size : it.flex_base_size;
        }
        double rem_free_init = main_definite ? (main_avail - fixed_sum) : 0.0;

        // Iterative freeze loop
        for (uint iter = 0; iter < c + 2; iter++) {
            bool any_unfrozen = false;
            double unfrozen_free = main_avail - gaps;
            double sum_flex_grow = 0.0;
            double sum_scaled_shrink = 0.0;

            for (uint k = 0; k < c; k++) {
                FlexItemWork* it = &local_items[s + k];
                unfrozen_free -= (it.main_margin_before + it.main_margin_after);
                if (it.frozen) {
                    unfrozen_free -= it.target_main_size;
                } else {
                    any_unfrozen = true;
                    unfrozen_free -= it.flex_base_size;
                    sum_flex_grow += it.flex_grow;
                    sum_scaled_shrink += it.flex_shrink * fmax2(1.0, it.flex_base_size);
                }
            }
            if (!any_unfrozen) break;

            double avail_for_flex = unfrozen_free;
            if (rem_free_init * avail_for_flex < 0.0) {
                avail_for_flex = 0.0;
            }

            if (growing && avail_for_flex > 0.0 && sum_flex_grow > 0.0) {
                double factor_sum = sum_flex_grow < 1.0 ? 1.0 : sum_flex_grow;
                for (uint k = 0; k < c; k++) {
                    FlexItemWork* it = &local_items[s + k];
                    if (!it.frozen) {
                        it.target_main_size = it.flex_base_size + avail_for_flex * (it.flex_grow / factor_sum);
                    }
                }
            } else if (!growing && avail_for_flex < 0.0 && sum_scaled_shrink > 0.0) {
                for (uint k = 0; k < c; k++) {
                    FlexItemWork* it = &local_items[s + k];
                    if (!it.frozen) {
                        double ratio = (it.flex_shrink * fmax2(1.0, it.flex_base_size)) / sum_scaled_shrink;
                        it.target_main_size = it.flex_base_size + avail_for_flex * ratio;
                    }
                }
            } else {
                for (uint k = 0; k < c; k++) {
                    FlexItemWork* it = &local_items[s + k];
                    if (!it.frozen) it.target_main_size = it.flex_base_size;
                }
            }

            // Clamp and check violations
            double total_violation = 0.0;
            for (uint k = 0; k < c; k++) {
                FlexItemWork* it = &local_items[s + k];
                if (it.frozen) continue;
                double unclamped = it.target_main_size;
                double clamped = clamp_val(unclamped, it.min_main, it.max_main);
                it.violation_min = clamped > unclamped + 1e-9;
                it.violation_max = clamped < unclamped - 1e-9;
                total_violation += (clamped - unclamped);
                it.target_main_size = clamped;
            }

            if (fabs2(total_violation) < 1e-7) {
                for (uint k = 0; k < c; k++) local_items[s + k].frozen = true;
                break;
            } else if (total_violation > 0.0) {
                for (uint k = 0; k < c; k++) {
                    if (!local_items[s + k].frozen && local_items[s + k].violation_min) {
                        local_items[s + k].frozen = true;
                    }
                }
            } else {
                for (uint k = 0; k < c; k++) {
                    if (!local_items[s + k].frozen && local_items[s + k].violation_max) {
                        local_items[s + k].frozen = true;
                    }
                }
            }
        }

        // Finalize line main size and lay out children to determine cross size
        double line_main = gaps;
        double line_cross = 0.0;
        double max_ascent = 0.0;
        double max_descent = 0.0;

        for (uint k = 0; k < c; k++) {
            FlexItemWork* it = &local_items[s + k];
            it.target_main_size = clamp_val(it.target_main_size, it.min_main, it.max_main);
            it.outer_main_size = it.target_main_size + it.main_margin_before + it.main_margin_after;
            line_main += it.outer_main_size;

            FlexNode* cn = &tr.nodes[it.node_idx];
            FlexStyle* cst = &cn.style;
            Align eff_align = (cst.align_self == Align.AUTO) ? st.align_items : cst.align_self;

            // Measure child with resolved main size
            double child_avail_w = row ? it.target_main_size : (cross_definite ? fmax2(0.0, cross_avail - it.cross_margin_before - it.cross_margin_after) : types::UNBOUNDED);
            double child_avail_h = row ? (cross_definite ? fmax2(0.0, cross_avail - it.cross_margin_before - it.cross_margin_after) : types::UNBOUNDED) : it.target_main_size;
            bool force_cw = row;
            bool force_ch = !row;

            layout_node_internal(tr, scratch, it.node_idx, child_avail_w, child_avail_h, force_cw, force_ch);
            double raw_cross = row ? cn.layout.height : cn.layout.width;
            double cmin = row ? cst.min_height : cst.min_width;
            double cmax = row ? cst.max_height : cst.max_width;
            it.cross_size = clamp_val(raw_cross, cmin, cmax);

            double outer_cross = it.cross_size + it.cross_margin_before + it.cross_margin_after;
            if (eff_align == Align.BASELINE && row) {
                double asc = it.cross_margin_before + (cst.baseline_offset > 0.0 ? cst.baseline_offset : it.cross_size * 0.8);
                double desc = outer_cross - asc;
                if (asc > max_ascent) max_ascent = asc;
                if (desc > max_descent) max_descent = desc;
                if (max_ascent + max_descent > line_cross) line_cross = max_ascent + max_descent;
            } else {
                if (outer_cross > line_cross) line_cross = outer_cross;
            }
        }

        // Single-line definite cross container takes container cross size
        if (n_lines == 1 && st.wrap == FlexWrap.NOWRAP && cross_definite) {
            line_cross = cross_avail;
        }
        ln.main_size = line_main;
        ln.cross_size = line_cross;
        ln.max_ascent = max_ascent;
        ln.used_free_space = main_definite ? (main_avail - line_main) : 0.0;
    }

    // Resolve container content dimensions if auto
    double content_main = 0.0;
    for (uint li = 0; li < n_lines; li++) {
        if (local_lines[li].main_size > content_main) content_main = local_lines[li].main_size;
    }
    double cross_gaps = (n_lines > 1) ? st.cross_gap * (double)(n_lines - 1) : 0.0;
    double content_cross = cross_gaps;
    for (uint li = 0; li < n_lines; li++) {
        content_cross += local_lines[li].cross_size;
    }

    double final_main = main_definite ? main_avail : content_main;
    double final_cross = cross_definite ? cross_avail : content_cross;

    double final_w = row ? (final_main + pad_w) : (final_cross + pad_w);
    double final_h = row ? (final_cross + pad_h) : (final_main + pad_h);
    if (!force_w) final_w = clamp_val(final_w, st.min_width, st.max_width);
    if (!force_h) final_h = clamp_val(final_h, st.min_height, st.max_height);

    double resolved_inner_main = fmax2(0.0, (row ? final_w : final_h) - pad_w);
    double resolved_inner_cross = fmax2(0.0, (row ? final_h : final_w) - pad_h);
    if (!row) {
        resolved_inner_main = fmax2(0.0, final_h - pad_h);
        resolved_inner_cross = fmax2(0.0, final_w - pad_w);
    }

    // Align-content across lines
    double cross_free = resolved_inner_cross - content_cross;
    if (n_lines == 1 && st.wrap == FlexWrap.NOWRAP) {
        local_lines[0].cross_size = resolved_inner_cross;
        cross_free = 0.0;
    } else if (st.align_content == Align.STRETCH && cross_free > 0.0 && n_lines > 0) {
        double add_each = cross_free / (double)n_lines;
        for (uint li = 0; li < n_lines; li++) {
            local_lines[li].cross_size += add_each;
        }
        cross_free = 0.0;
    }

    double cur_cross = 0.0;
    double between_cross = st.cross_gap;
    if (cross_free > 0.0 && n_lines > 0) {
        if (st.align_content == Align.FLEX_END) {
            cur_cross = cross_free;
        } else if (st.align_content == Align.CENTER) {
            cur_cross = cross_free * 0.5;
        } else if (st.align_content == Align.SPACE_BETWEEN && n_lines > 1) {
            between_cross += cross_free / (double)(n_lines - 1);
        } else if (st.align_content == Align.SPACE_AROUND) {
            double step = cross_free / (double)n_lines;
            cur_cross = step * 0.5;
            between_cross += step;
        }
    }

    for (uint li = 0; li < n_lines; li++) {
        local_lines[li].cross_offset = cur_cross;
        cur_cross += local_lines[li].cross_size + between_cross;
    }

    // Main-axis justify-content and cross-axis align-items per line
    for (uint li = 0; li < n_lines; li++) {
        FlexLine* ln = &local_lines[li];
        uint s = ln.start_idx;
        uint c = ln.count;
        double free_main = resolved_inner_main - ln.main_size;

        double lead = 0.0;
        double step_gap = st.main_gap;
        if (free_main > 0.0) {
            switch (st.justify_content) {
                case JustifyContent.FLEX_START:
                    lead = 0.0;
                case JustifyContent.FLEX_END:
                    lead = free_main;
                case JustifyContent.CENTER:
                    lead = free_main * 0.5;
                case JustifyContent.SPACE_BETWEEN:
                    if (c > 1) step_gap += free_main / (double)(c - 1);
                case JustifyContent.SPACE_AROUND:
                    double sa = free_main / (double)c;
                    lead = sa * 0.5;
                    step_gap += sa;
                case JustifyContent.SPACE_EVENLY:
                    double se = free_main / (double)(c + 1);
                    lead = se;
                    step_gap += se;
            }
        }

        double cursor = lead;
        for (uint k = 0; k < c; k++) {
            uint item_idx = rev ? (s + c - 1 - k) : (s + k);
            FlexItemWork* it = &local_items[item_idx];
            it.main_pos = cursor + it.main_margin_before;
            cursor += it.outer_main_size + step_gap;

            FlexNode* cn = &tr.nodes[it.node_idx];
            FlexStyle* cst = &cn.style;
            Align eff_align = (cst.align_self == Align.AUTO) ? st.align_items : cst.align_self;
            bool child_auto_cross = row ? (cst.height < 0.0) : (cst.width < 0.0);

            if (eff_align == Align.STRETCH && child_auto_cross) {
                double avail_c = fmax2(0.0, ln.cross_size - it.cross_margin_before - it.cross_margin_after);
                double cmin = row ? cst.min_height : cst.min_width;
                double cmax = row ? cst.max_height : cst.max_width;
                double stretched = clamp_val(avail_c, cmin, cmax);
                if (fabs2(stretched - it.cross_size) > 1e-6) {
                    it.cross_size = stretched;
                    double cw = row ? it.target_main_size : stretched;
                    double ch = row ? stretched : it.target_main_size;
                    layout_node_internal(tr, scratch, it.node_idx, cw, ch, true, true);
                }
            }

            double c_free = ln.cross_size - (it.cross_size + it.cross_margin_before + it.cross_margin_after);
            double local_cross = it.cross_margin_before;
            switch (eff_align) {
                case Align.FLEX_END:
                    local_cross += c_free;
                case Align.CENTER:
                    local_cross += c_free * 0.5;
                case Align.BASELINE:
                    if (row) {
                        double asc = cst.baseline_offset > 0.0 ? cst.baseline_offset : it.cross_size * 0.8;
                        local_cross = fmax2(it.cross_margin_before, ln.max_ascent - asc);
                    }
                default:
                    // FLEX_START / STRETCH
                    local_cross = it.cross_margin_before;
            }

            double line_cross_pos = ln.cross_offset + local_cross;
            if (st.wrap == FlexWrap.WRAP_REVERSE) {
                line_cross_pos = resolved_inner_cross - (ln.cross_offset + local_cross + it.cross_size);
            }
            it.cross_pos = line_cross_pos;

            if (row) {
                cn.layout.x = st.padding.left + it.main_pos;
                cn.layout.y = st.padding.top + it.cross_pos;
            } else {
                cn.layout.x = st.padding.left + it.cross_pos;
                cn.layout.y = st.padding.top + it.main_pos;
            }
        }

        // Accumulate line-run slice metrics hash
        ulong m = ((ulong)li << 48) ^ ((ulong)c << 32) ^ ((ulong)(long)(ln.main_size * 16.0) << 16) ^ (ulong)(long)(ln.cross_size * 16.0);
        scratch.line_metrics_hash ^= m;
        scratch.line_metrics_hash *= 1099511628211;
    }

    node.layout.width = final_w;
    node.layout.height = final_h;
    node.layout.content_width = content_main;
    node.layout.content_height = content_cross;
    node.layout.line_count = n_lines;

    scratch.item_top = saved_item_top;
    scratch.line_top = saved_line_top;
}

fn ulong solve_flexbox(FlexTree* tr, int root_idx, double viewport_w, double viewport_h) {
    g_scratch.item_top = 0;
    g_scratch.line_top = 0;
    g_scratch.line_metrics_hash = 14695981039346656037;
    layout_node_internal(tr, &g_scratch, root_idx, viewport_w, viewport_h, true, true);
    return g_scratch.line_metrics_hash;
}

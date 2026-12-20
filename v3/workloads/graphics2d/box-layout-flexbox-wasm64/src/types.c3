module types;

const uint MAX_NODES = 512;
const uint MAX_LINES = 128;
const uint MAX_ITEMS_PER_PASS = 256;

enum FlexDirection : char {
    ROW,
    ROW_REVERSE,
    COLUMN,
    COLUMN_REVERSE,
}

enum FlexWrap : char {
    NOWRAP,
    WRAP,
    WRAP_REVERSE,
}

enum JustifyContent : char {
    FLEX_START,
    FLEX_END,
    CENTER,
    SPACE_BETWEEN,
    SPACE_AROUND,
    SPACE_EVENLY,
}

enum Align : char {
    AUTO,
    STRETCH,
    FLEX_START,
    FLEX_END,
    CENTER,
    BASELINE,
    SPACE_BETWEEN,
    SPACE_AROUND,
}

const double AUTO_SIZE = -1.0;
const double UNBOUNDED = 1.0e9;

struct Edges {
    double left;
    double right;
    double top;
    double bottom;
}

struct FlexStyle {
    FlexDirection direction;
    FlexWrap wrap;
    JustifyContent justify_content;
    Align align_items;
    Align align_self;
    Align align_content;

    double width;       // < 0 means auto
    double height;      // < 0 means auto
    double min_width;
    double max_width;
    double min_height;
    double max_height;

    double flex_grow;
    double flex_shrink;
    double flex_basis;  // < 0 means auto
    double flex_basis_pct; // > 0 means percentage of container inner main size

    double main_gap;
    double cross_gap;
    double baseline_offset;

    Edges padding;
    Edges margin;
}

struct FlexLayout {
    double x;
    double y;
    double width;
    double height;
    double content_width;
    double content_height;
    uint line_count;
}

struct FlexNode {
    int parent;
    int first_child;
    int last_child;
    int next_sibling;
    uint child_count;
    FlexStyle style;
    FlexLayout layout;
}

struct FlexLine {
    uint start_idx;
    uint count;
    double main_size;
    double cross_size;
    double max_ascent;
    double cross_offset;
    double used_free_space;
}

struct FlexItemWork {
    int node_idx;
    double flex_base_size;
    double hypothetical_main_size;
    double target_main_size;
    double outer_main_size;
    double main_margin_before;
    double main_margin_after;
    double cross_margin_before;
    double cross_margin_after;
    double min_main;
    double max_main;
    double flex_grow;
    double flex_shrink;
    double cross_size;
    double main_pos;
    double cross_pos;
    bool frozen;
    bool violation_min;
    bool violation_max;
}

fn FlexStyle default_style() {
    FlexStyle s;
    s.direction = FlexDirection.ROW;
    s.wrap = FlexWrap.NOWRAP;
    s.justify_content = JustifyContent.FLEX_START;
    s.align_items = Align.STRETCH;
    s.align_self = Align.AUTO;
    s.align_content = Align.STRETCH;
    s.width = AUTO_SIZE;
    s.height = AUTO_SIZE;
    s.min_width = 0.0;
    s.max_width = UNBOUNDED;
    s.min_height = 0.0;
    s.max_height = UNBOUNDED;
    s.flex_grow = 0.0;
    s.flex_shrink = 1.0;
    s.flex_basis = AUTO_SIZE;
    s.flex_basis_pct = 0.0;
    s.main_gap = 0.0;
    s.cross_gap = 0.0;
    s.baseline_offset = 0.0;
    return s;
}

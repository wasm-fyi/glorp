use bitflags::bitflags;
use glam::Vec4;

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum FlexDirection {
    Row,
    Column,
}

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum FlexWrap {
    NoWrap,
    Wrap,
}

#[allow(dead_code)]
#[derive(Copy, Clone, Eq, PartialEq)]
pub enum JustifyContent {
    FlexStart,
    Center,
    FlexEnd,
    SpaceBetween,
    SpaceAround,
}

#[allow(dead_code)]
#[derive(Copy, Clone, Eq, PartialEq)]
pub enum AlignItems {
    Stretch,
    FlexStart,
    Center,
    FlexEnd,
    Baseline,
}

#[derive(Copy, Clone, Eq, PartialEq)]
pub enum MeasureMode {
    Undefined,
    Exactly,
    AtMost,
}

#[allow(dead_code)]
#[derive(Copy, Clone)]
pub enum Dimension {
    Auto,
    Points(f32),
    Percent(f32),
}

impl Dimension {
    pub fn resolve(self, owner_size: f32) -> Option<f32> {
        match self {
            Dimension::Auto => None,
            Dimension::Points(v) => Some(v),
            Dimension::Percent(p) => {
                if owner_size.is_finite() {
                    Some(owner_size * p * 0.01)
                } else {
                    None
                }
            }
        }
    }
}

bitflags! {
    #[derive(Copy, Clone, Eq, PartialEq)]
    pub struct NodeFlags: u8 {
        const DIRTY             = 0b0000_0001;
        const HAS_NEW_LAYOUT    = 0b0000_0010;
        const IS_TEXT_LEAF      = 0b0000_0100;
        const BASELINE_EXPLICIT = 0b0000_1000;
    }
}

#[derive(Copy, Clone)]
pub struct Style {
    pub flex_direction: FlexDirection,
    pub flex_wrap: FlexWrap,
    pub justify_content: JustifyContent,
    pub align_items: AlignItems,
    pub flex_grow: f32,
    pub flex_shrink: f32,
    pub flex_basis: Dimension,
    pub width: Dimension,
    pub height: Dimension,
    pub min_width: Option<f32>,
    pub max_width: Option<f32>,
    pub min_height: Option<f32>,
    pub max_height: Option<f32>,
    /// [top, right, bottom, left]
    pub margin: Vec4,
    pub padding: Vec4,
    pub border: Vec4,
    pub gap_main: f32,
    pub gap_cross: f32,
    pub intrinsic_w: f32,
    pub intrinsic_h: f32,
    pub explicit_baseline: f32,
}

impl Default for Style {
    fn default() -> Self {
        Self {
            flex_direction: FlexDirection::Column,
            flex_wrap: FlexWrap::NoWrap,
            justify_content: JustifyContent::FlexStart,
            align_items: AlignItems::Stretch,
            flex_grow: 0.0,
            flex_shrink: 1.0,
            flex_basis: Dimension::Auto,
            width: Dimension::Auto,
            height: Dimension::Auto,
            min_width: None,
            max_width: None,
            min_height: None,
            max_height: None,
            margin: Vec4::ZERO,
            padding: Vec4::ZERO,
            border: Vec4::ZERO,
            gap_main: 0.0,
            gap_cross: 0.0,
            intrinsic_w: 0.0,
            intrinsic_h: 0.0,
            explicit_baseline: 0.0,
        }
    }
}

impl Style {
    #[inline]
    pub fn is_row(&self) -> bool {
        matches!(self.flex_direction, FlexDirection::Row)
    }

    #[inline]
    pub fn inner_edges(&self) -> Vec4 {
        self.padding + self.border
    }

    #[inline]
    pub fn main_edges(&self) -> f32 {
        let e = self.inner_edges();
        if self.is_row() { e.y + e.w } else { e.x + e.z }
    }

    #[inline]
    pub fn cross_edges(&self) -> f32 {
        let e = self.inner_edges();
        if self.is_row() { e.x + e.z } else { e.y + e.w }
    }

    #[inline]
    pub fn main_start(&self) -> f32 {
        let e = self.inner_edges();
        if self.is_row() { e.w } else { e.x }
    }

    #[inline]
    pub fn cross_start(&self) -> f32 {
        let e = self.inner_edges();
        if self.is_row() { e.x } else { e.w }
    }

    #[inline]
    pub fn clamp_w(&self, w: f32) -> f32 {
        let mut r = w;
        if let Some(mx) = self.max_width { r = r.min(mx); }
        if let Some(mn) = self.min_width { r = r.max(mn); }
        r.max(0.0)
    }

    #[inline]
    pub fn clamp_h(&self, h: f32) -> f32 {
        let mut r = h;
        if let Some(mx) = self.max_height { r = r.min(mx); }
        if let Some(mn) = self.min_height { r = r.max(mn); }
        r.max(0.0)
    }
}

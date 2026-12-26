//! Media processing sizing, aspect-ratio clamping, and bitrate caps for A13 Bionic.

use vesper_core::PerfMode;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MediaPolicy {
    pub max_thumbnail_px: u32,
    pub max_video_height: u32,
    pub max_audio_bitrate_kbps: u32,
    pub prefetch_limit: u32,
}

pub fn policy_for_mode(mode: PerfMode) -> MediaPolicy {
    match mode {
        PerfMode::Performance => MediaPolicy {
            max_thumbnail_px: 1024,
            max_video_height: 2160,
            max_audio_bitrate_kbps: 256,
            prefetch_limit: 24,
        },
        PerfMode::Balanced => MediaPolicy {
            max_thumbnail_px: 768,
            max_video_height: 1080,
            max_audio_bitrate_kbps: 192,
            prefetch_limit: 12,
        },
        PerfMode::BatterySaver => MediaPolicy {
            max_thumbnail_px: 512,
            max_video_height: 720,
            max_audio_bitrate_kbps: 128,
            prefetch_limit: 4,
        },
        PerfMode::UltraLight => MediaPolicy {
            max_thumbnail_px: 384,
            max_video_height: 480,
            max_audio_bitrate_kbps: 96,
            prefetch_limit: 0,
        },
        PerfMode::ThermalProtection => MediaPolicy {
            max_thumbnail_px: 384,
            max_video_height: 480,
            max_audio_bitrate_kbps: 96,
            prefetch_limit: 0,
        },
    }
}

pub fn fit_thumbnail_dims(src_w: u32, src_h: u32, max_edge: u32) -> (u32, u32) {
    if src_w == 0 || src_h == 0 || max_edge == 0 {
        return (0, 0);
    }
    let longest = src_w.max(src_h);
    if longest <= max_edge {
        return (src_w, src_h);
    }
    let w = ((src_w as u64 * max_edge as u64) / longest as u64).max(1) as u32;
    let h = ((src_h as u64 * max_edge as u64) / longest as u64).max(1) as u32;
    (w, h)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fits_dimensions_preserving_aspect_ratio() {
        assert_eq!(fit_thumbnail_dims(4000, 2000, 1000), (1000, 500));
        assert_eq!(fit_thumbnail_dims(500, 300, 1000), (500, 300));
        assert_eq!(policy_for_mode(PerfMode::ThermalProtection).max_video_height, 480);
    }
}

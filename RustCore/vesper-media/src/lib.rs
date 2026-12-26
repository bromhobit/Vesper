//! Media processing sizing, aspect-ratio clamping, bitrate caps, binary header
//! parsing (PNG, JPEG/EXIF, WebP, GIF, MP4/MOV, OGG/Opus), RGBA thumbnail
//! downscaling, and 64-bit perceptual `dhash64` deduplication.

pub mod parser;
pub mod thumb;

pub use parser::{inspect_media, MediaKind, MediaMetadata};
pub use thumb::{dhash64_rgba, generate_thumbnail_rgba, hamming_distance};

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

    #[test]
    fn parses_png_jpeg_exif_webp_gif_mp4_and_opus_headers() {
        // PNG 640x480
        let mut png = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13];
        png.extend_from_slice(b"IHDR");
        png.extend_from_slice(&640u32.to_be_bytes());
        png.extend_from_slice(&480u32.to_be_bytes());
        let mp = inspect_media(&png);
        assert_eq!(mp.kind, MediaKind::Png);
        assert_eq!((mp.width, mp.height), (640, 480));

        // JPEG SOF0 320x240 + EXIF Orientation=6 (little-endian TIFF)
        // APP1 payload: "Exif\0\0"(6) + TIFF header(8) + count(2) + entry(12) + nextIFD(4) = 32 bytes -> seg_len = 34 (0x0022)
        let mut jpeg = vec![0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x22];
        jpeg.extend_from_slice(b"Exif\0\0II");
        jpeg.extend_from_slice(&42u16.to_le_bytes());
        jpeg.extend_from_slice(&8u32.to_le_bytes());
        jpeg.extend_from_slice(&1u16.to_le_bytes()); // 1 IFD entry
        jpeg.extend_from_slice(&0x0112u16.to_le_bytes()); // Orientation tag
        jpeg.extend_from_slice(&3u16.to_le_bytes()); // SHORT
        jpeg.extend_from_slice(&1u32.to_le_bytes()); // count=1
        jpeg.extend_from_slice(&6u16.to_le_bytes()); // value=6
        jpeg.extend_from_slice(&0u16.to_le_bytes()); // value pad
        jpeg.extend_from_slice(&0u32.to_le_bytes()); // next IFD offset = 0
        // SOF0 payload: precision(1) + height(2) + width(2) + comps(1) + comp_spec(3*3=9) = 15 -> seg_len = 17 (0x0011)
        jpeg.extend_from_slice(&[0xFF, 0xC0, 0x00, 0x11, 8]);
        jpeg.extend_from_slice(&240u16.to_be_bytes());
        jpeg.extend_from_slice(&320u16.to_be_bytes());
        jpeg.push(3);
        jpeg.extend_from_slice(&[0u8; 9]);
        jpeg.extend_from_slice(&[0xFF, 0xD9]);
        let mj = inspect_media(&jpeg);
        assert_eq!(mj.kind, MediaKind::Jpeg);
        assert_eq!((mj.width, mj.height), (320, 240));
        assert_eq!(mj.exif_orientation, 6);

        // WebP VP8X animated 100x50
        let mut webp = b"RIFF\x16\0\0\0WEBPVP8X\x0A\0\0\0".to_vec();
        webp.extend_from_slice(&[0x02, 0, 0, 0]); // animation bit
        webp.extend_from_slice(&[99, 0, 0]); // width - 1
        webp.extend_from_slice(&[49, 0, 0]); // height - 1
        let mw = inspect_media(&webp);
        assert_eq!(mw.kind, MediaKind::WebP);
        assert_eq!((mw.width, mw.height), (100, 50));
        assert!(mw.animated);

        // GIF89a 120x80 animated
        let mut gif = b"GIF89a".to_vec();
        gif.extend_from_slice(&120u16.to_le_bytes());
        gif.extend_from_slice(&80u16.to_le_bytes());
        gif.extend_from_slice(b"xxxNETSCAPE2.0xxx");
        let mg = inspect_media(&gif);
        assert_eq!(mg.kind, MediaKind::Gif);
        assert_eq!((mg.width, mg.height), (120, 80));
        assert!(mg.animated);

        // MP4 ftyp + moov/mvhd duration=2500ms
        let mut mp4 = vec![];
        mp4.extend_from_slice(&16u32.to_be_bytes());
        mp4.extend_from_slice(b"ftypisom");
        mp4.extend_from_slice(&0u32.to_be_bytes());
        let mut mvhd = vec![];
        mvhd.extend_from_slice(&28u32.to_be_bytes());
        mvhd.extend_from_slice(b"mvhd");
        mvhd.extend_from_slice(&[0u8; 12]); // v0 + flags + ctime + mtime
        mvhd.extend_from_slice(&1000u32.to_be_bytes()); // timescale
        mvhd.extend_from_slice(&2500u32.to_be_bytes()); // duration = 2.5s
        mp4.extend_from_slice(&((8 + mvhd.len()) as u32).to_be_bytes());
        mp4.extend_from_slice(b"moov");
        mp4.extend_from_slice(&mvhd);
        let mm = inspect_media(&mp4);
        assert_eq!(mm.kind, MediaKind::Mp4Mov);
        assert_eq!(mm.duration_ms, 2500);
        assert_eq!(mm.brand, "mp4");

        // OGG/Opus voice note
        let mut ogg = b"OggS".to_vec();
        ogg.extend_from_slice(&[0u8; 22]);
        ogg.push(1); // 1 segment
        ogg.push(19);
        ogg.extend_from_slice(b"OpusHead\x01\x01");
        let mo = inspect_media(&ogg);
        assert_eq!(mo.kind, MediaKind::OggOpus);
        assert!(mo.has_opus_header);
        assert_eq!(mo.brand, "OPUS");
    }

    #[test]
    fn generates_thumbnail_and_perceptual_dhash64() {
        let w = 32u32;
        let h = 16u32;
        let mut grad = Vec::with_capacity((w * h * 4) as usize);
        let mut grad_slightly_brighter = Vec::with_capacity((w * h * 4) as usize);
        for y in 0..h {
            for x in 0..w {
                let v = ((x * 240) / (w - 1)) as u8;
                let g = ((y * 120) / (h - 1)) as u8;
                grad.extend_from_slice(&[v, g, v, 255]);
                grad_slightly_brighter.extend_from_slice(&[v.saturating_add(5), g.saturating_add(3), v.saturating_add(5), 255]);
            }
        }
        let thumb = generate_thumbnail_rgba(&grad, w, h, 8, 4).unwrap();
        assert_eq!(thumb.len(), 8 * 4 * 4);
        let up = generate_thumbnail_rgba(&thumb, 8, 4, 16, 8).unwrap();
        assert_eq!(up.len(), 16 * 8 * 4);

        let h1 = dhash64_rgba(&grad, w, h).unwrap();
        let h2 = dhash64_rgba(&grad_slightly_brighter, w, h).unwrap();
        assert!(hamming_distance(h1, h2) <= 4);

        // Inverted gradient must have high Hamming distance.
        let mut inv = vec![0u8; grad.len()];
        for (i, &b) in grad.iter().enumerate() {
            inv[i] = if i % 4 == 3 { 255 } else { 255 - b };
        }
        let h_inv = dhash64_rgba(&inv, w, h).unwrap();
        assert!(hamming_distance(h1, h_inv) >= 48);

        // Truncated buffer safely returns None.
        assert!(generate_thumbnail_rgba(&[0u8; 10], 8, 8, 4, 4).is_none());
    }
}

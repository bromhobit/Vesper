//! Pure-Rust, zero-dependency, bounds-checked binary header/metadata parser for
//! PNG, JPEG (SOF0/SOF2 + EXIF orientation), WebP (VP8/VP8L/VP8X), GIF,
//! MP4/MOV (`ftyp`/`mvhd`), and OGG/Opus voice notes.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MediaKind {
    Unknown,
    Png,
    Jpeg,
    WebP,
    Gif,
    Mp4Mov,
    OggOpus,
}

impl MediaKind {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Unknown => "unknown",
            Self::Png => "png",
            Self::Jpeg => "jpeg",
            Self::WebP => "webp",
            Self::Gif => "gif",
            Self::Mp4Mov => "mp4_mov",
            Self::OggOpus => "ogg_opus",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaMetadata {
    pub kind: MediaKind,
    pub width: u32,
    pub height: u32,
    /// EXIF Orientation tag (`1..=8`) for JPEG when present.
    pub exif_orientation: u8,
    /// Duration in milliseconds for MP4/MOV or GIF/WebP hints when parsed.
    pub duration_ms: u64,
    /// True if image appears animated (e.g. WebP VP8X animation flag or multi-frame GIF).
    pub animated: bool,
    /// True if container contains an Opus identification header (`OpusHead`).
    pub has_opus_header: bool,
    /// Short ASCII brand/format label (e.g. `"isom"`, `"qt  "`, `"GIF89a"`).
    pub brand: &'static str,
}

impl Default for MediaMetadata {
    fn default() -> Self {
        Self {
            kind: MediaKind::Unknown,
            width: 0,
            height: 0,
            exif_orientation: 1,
            duration_ms: 0,
            animated: false,
            has_opus_header: false,
            brand: "",
        }
    }
}

/// Inspects raw media bytes safely without panicking or allocating.
pub fn inspect_media(data: &[u8]) -> MediaMetadata {
    if let Some(m) = parse_png(data) {
        return m;
    }
    if let Some(m) = parse_jpeg(data) {
        return m;
    }
    if let Some(m) = parse_webp(data) {
        return m;
    }
    if let Some(m) = parse_gif(data) {
        return m;
    }
    if let Some(m) = parse_mp4_mov(data) {
        return m;
    }
    if let Some(m) = parse_ogg_opus(data) {
        return m;
    }
    MediaMetadata::default()
}

fn read_u16_be(b: &[u8], off: usize) -> Option<u16> {
    let s = b.get(off..off.checked_add(2)?)?;
    Some(u16::from_be_bytes([s[0], s[1]]))
}

fn read_u16_le(b: &[u8], off: usize) -> Option<u16> {
    let s = b.get(off..off.checked_add(2)?)?;
    Some(u16::from_le_bytes([s[0], s[1]]))
}

fn read_u24_le(b: &[u8], off: usize) -> Option<u32> {
    let s = b.get(off..off.checked_add(3)?)?;
    Some(u32::from_le_bytes([s[0], s[1], s[2], 0]))
}

fn read_u32_be(b: &[u8], off: usize) -> Option<u32> {
    let s = b.get(off..off.checked_add(4)?)?;
    Some(u32::from_be_bytes([s[0], s[1], s[2], s[3]]))
}

fn read_u64_be(b: &[u8], off: usize) -> Option<u64> {
    let s = b.get(off..off.checked_add(8)?)?;
    Some(u64::from_be_bytes([
        s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7],
    ]))
}

fn parse_png(data: &[u8]) -> Option<MediaMetadata> {
    const SIG: [u8; 8] = [0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A];
    if data.len() < 24 || data[..8] != SIG {
        return None;
    }
    if data.get(12..16)? != b"IHDR" {
        return None;
    }
    let width = read_u32_be(data, 16)?;
    let height = read_u32_be(data, 20)?;
    Some(MediaMetadata {
        kind: MediaKind::Png,
        width,
        height,
        brand: "PNG",
        ..Default::default()
    })
}

fn parse_jpeg(data: &[u8]) -> Option<MediaMetadata> {
    if data.len() < 4 || data[0] != 0xFF || data[1] != 0xD8 {
        return None;
    }
    let mut meta = MediaMetadata {
        kind: MediaKind::Jpeg,
        brand: "JPEG",
        ..Default::default()
    };

    let mut pos = 2usize;
    while pos + 1 < data.len() {
        // Skip padding 0xFF bytes.
        while pos < data.len() && data[pos] == 0xFF {
            pos += 1;
        }
        if pos >= data.len() {
            break;
        }
        let marker = data[pos];
        pos += 1;

        if marker == 0xD9 || marker == 0xDA {
            // EOI or SOS (entropy-coded scan follows).
            break;
        }
        if marker == 0x01 || (0xD0..=0xD8).contains(&marker) {
            continue;
        }

        let seg_len = read_u16_be(data, pos)? as usize;
        if seg_len < 2 {
            break;
        }
        let payload_start = pos + 2;
        let Some(payload_end) = pos.checked_add(seg_len) else {
            break;
        };
        if payload_end > data.len() {
            break;
        }
        let payload = &data[payload_start..payload_end];

        // SOF0 (baseline DCT) or SOF2 (progressive DCT)
        if (marker == 0xC0 || marker == 0xC2) && payload.len() >= 5 {
            meta.height = read_u16_be(payload, 1)? as u32;
            meta.width = read_u16_be(payload, 3)? as u32;
            if marker == 0xC2 {
                meta.brand = "JPEG-PROG";
            }
        } else if marker == 0xE1 && payload.starts_with(b"Exif\0\0") {
            if let Some(orient) = parse_exif_orientation(&payload[6..]) {
                meta.exif_orientation = orient;
            }
        }

        pos = payload_end;
    }

    Some(meta)
}

fn parse_exif_orientation(tiff: &[u8]) -> Option<u8> {
    if tiff.len() < 8 {
        return None;
    }
    let little_endian = match &tiff[0..2] {
        b"II" => true,
        b"MM" => false,
        _ => return None,
    };
    let read16 = |off: usize| -> Option<u16> {
        if little_endian {
            read_u16_le(tiff, off)
        } else {
            read_u16_be(tiff, off)
        }
    };
    let read32 = |off: usize| -> Option<u32> {
        let s = tiff.get(off..off.checked_add(4)?)?;
        Some(if little_endian {
            u32::from_le_bytes([s[0], s[1], s[2], s[3]])
        } else {
            u32::from_be_bytes([s[0], s[1], s[2], s[3]])
        })
    };

    if read16(2)? != 42 {
        return None;
    }
    let ifd_off = read32(4)? as usize;
    let count = read16(ifd_off)? as usize;
    let entries_start = ifd_off.checked_add(2)?;

    for i in 0..count.min(128) {
        let e = entries_start.checked_add(i.checked_mul(12)?)?;
        if e.checked_add(12)? > tiff.len() {
            break;
        }
        let tag = read16(e)?;
        if tag == 0x0112 {
            // Orientation (SHORT, count=1) stored in first 2 bytes of value field.
            let val = read16(e + 8)?;
            if (1..=8).contains(&val) {
                return Some(val as u8);
            }
            return None;
        }
    }
    None
}

fn parse_webp(data: &[u8]) -> Option<MediaMetadata> {
    if data.len() < 16 || &data[0..4] != b"RIFF" || &data[8..12] != b"WEBP" {
        return None;
    }
    let mut meta = MediaMetadata {
        kind: MediaKind::WebP,
        brand: "WEBP",
        ..Default::default()
    };
    let chunk_fourcc = data.get(12..16)?;
    let chunk_payload = data.get(20..)?;

    match chunk_fourcc {
        b"VP8X" if chunk_payload.len() >= 10 => {
            meta.animated = (chunk_payload[0] & 0x02) != 0;
            meta.width = read_u24_le(chunk_payload, 4)? + 1;
            meta.height = read_u24_le(chunk_payload, 7)? + 1;
            meta.brand = "VP8X";
        }
        b"VP8L" if chunk_payload.len() >= 5 && chunk_payload[0] == 0x2F => {
            let b1 = chunk_payload[1] as u32;
            let b2 = chunk_payload[2] as u32;
            let b3 = chunk_payload[3] as u32;
            let b4 = chunk_payload[4] as u32;
            meta.width = (b1 | ((b2 & 0x3F) << 8)) + 1;
            meta.height = (((b2 >> 6) | (b3 << 2) | ((b4 & 0x0F) << 10))) + 1;
            meta.brand = "VP8L";
        }
        b"VP8 " if chunk_payload.len() >= 10 => {
            // Check VP8 keyframe start code `9D 01 2A` at bytes 3..6.
            if chunk_payload[3..6] == [0x9D, 0x01, 0x2A] {
                meta.width = (read_u16_le(chunk_payload, 6)? & 0x3FFF) as u32;
                meta.height = (read_u16_le(chunk_payload, 8)? & 0x3FFF) as u32;
            }
            meta.brand = "VP8";
        }
        _ => {}
    }

    Some(meta)
}

fn parse_gif(data: &[u8]) -> Option<MediaMetadata> {
    if data.len() < 10 {
        return None;
    }
    let brand = match &data[0..6] {
        b"GIF87a" => "GIF87a",
        b"GIF89a" => "GIF89a",
        _ => return None,
    };
    let width = read_u16_le(data, 6)? as u32;
    let height = read_u16_le(data, 8)? as u32;
    // Heuristic: detect NETSCAPE2.0 animation extension if present in header window.
    let window = &data[..data.len().min(1024)];
    let animated = window.windows(11).any(|w| w == b"NETSCAPE2.0");
    Some(MediaMetadata {
        kind: MediaKind::Gif,
        width,
        height,
        animated,
        brand,
        ..Default::default()
    })
}

fn parse_mp4_mov(data: &[u8]) -> Option<MediaMetadata> {
    if data.len() < 12 || &data[4..8] != b"ftyp" {
        return None;
    }
    let major = &data[8..12];
    let brand = if major == b"qt  " {
        "qt"
    } else if major == b"isom" || major == b"mp41" || major == b"mp42" || major == b"M4V " || major == b"avc1" {
        "mp4"
    } else {
        "isobmff"
    };

    let mut meta = MediaMetadata {
        kind: MediaKind::Mp4Mov,
        brand,
        ..Default::default()
    };

    // Walk top-level boxes (bounded) to locate `moov` -> `mvhd` for duration.
    let mut pos = 0usize;
    let mut boxes_seen = 0usize;
    while pos + 8 <= data.len() && boxes_seen < 64 {
        boxes_seen += 1;
        let size32 = read_u32_be(data, pos)? as usize;
        let btype = &data[pos + 4..pos + 8];
        let (box_size, header_len) = if size32 == 1 {
            if pos + 16 > data.len() {
                break;
            }
            (read_u64_be(data, pos + 8)? as usize, 16usize)
        } else if size32 == 0 {
            (data.len() - pos, 8usize)
        } else {
            (size32, 8usize)
        };
        if box_size < header_len {
            break;
        }
        let end = pos.saturating_add(box_size).min(data.len());
        if btype == b"moov" {
            if let Some(dur) = find_mvhd_duration_ms(&data[pos + header_len..end]) {
                meta.duration_ms = dur;
            }
            break;
        }
        if pos.checked_add(box_size).is_none() || end <= pos {
            break;
        }
        pos = end;
    }

    Some(meta)
}

fn find_mvhd_duration_ms(moov_body: &[u8]) -> Option<u64> {
    let mut pos = 0usize;
    let mut boxes_seen = 0usize;
    while pos + 8 <= moov_body.len() && boxes_seen < 32 {
        boxes_seen += 1;
        let size = read_u32_be(moov_body, pos)? as usize;
        let btype = &moov_body[pos + 4..pos + 8];
        if size < 8 || pos.checked_add(size)? > moov_body.len() {
            break;
        }
        if btype == b"mvhd" {
            let p = &moov_body[pos + 8..pos + size];
            let version = *p.first()?;
            if version == 0 && p.len() >= 20 {
                let timescale = read_u32_be(p, 12)? as u64;
                let duration = read_u32_be(p, 16)? as u64;
                if timescale > 0 {
                    return Some(duration.saturating_mul(1000) / timescale);
                }
            } else if version == 1 && p.len() >= 32 {
                let timescale = read_u32_be(p, 20)? as u64;
                let duration = read_u64_be(p, 24)?;
                if timescale > 0 {
                    return Some(duration.saturating_mul(1000) / timescale);
                }
            }
            return None;
        }
        pos += size;
    }
    None
}

fn parse_ogg_opus(data: &[u8]) -> Option<MediaMetadata> {
    if data.len() < 28 || &data[0..4] != b"OggS" {
        return None;
    }
    let num_segments = *data.get(26)? as usize;
    let payload_off = 27usize.checked_add(num_segments)?;
    let has_opus = data
        .get(payload_off..data.len().min(payload_off + 32))
        .map(|s| s.starts_with(b"OpusHead"))
        .unwrap_or(false);
    Some(MediaMetadata {
        kind: MediaKind::OggOpus,
        has_opus_header: has_opus,
        brand: if has_opus { "OPUS" } else { "OGG" },
        ..Default::default()
    })
}

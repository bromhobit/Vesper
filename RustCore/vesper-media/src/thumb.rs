//! Pure-Rust RGBA thumbnail downscaler (area-box / bilinear) and 64-bit
//! perceptual difference hash (`dhash64`) for thumbnail deduplication.

/// Downscales an RGBA8888 image (`src_w * src_h * 4` bytes) to `(dst_w, dst_h)`
/// using integer-safe area averaging when shrinking and bilinear sampling when enlarging.
/// Returns `None` on invalid dimensions or truncated input.
pub fn generate_thumbnail_rgba(
    src: &[u8],
    src_w: u32,
    src_h: u32,
    dst_w: u32,
    dst_h: u32,
) -> Option<Vec<u8>> {
    if src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 {
        return None;
    }
    let expected = (src_w as usize).checked_mul(src_h as usize)?.checked_mul(4)?;
    if src.len() < expected {
        return None;
    }
    let out_len = (dst_w as usize).checked_mul(dst_h as usize)?.checked_mul(4)?;
    // Cap absurd single-call thumbnail output at 64 MiB.
    if out_len > 64 * 1024 * 1024 {
        return None;
    }

    let mut out = vec![0u8; out_len];
    let sw = src_w as u64;
    let sh = src_h as u64;
    let dw = dst_w as u64;
    let dh = dst_h as u64;

    if dst_w <= src_w && dst_h <= src_h {
        // Area-box averaging for crisp, aliasing-free downscaling.
        for dy in 0..dh {
            let y0 = (dy * sh) / dh;
            let y1 = (((dy + 1) * sh) + dh - 1) / dh;
            let y_end = y1.min(sh).max(y0 + 1);
            for dx in 0..dw {
                let x0 = (dx * sw) / dw;
                let x1 = (((dx + 1) * sw) + dw - 1) / dw;
                let x_end = x1.min(sw).max(x0 + 1);

                let mut r_sum = 0u64;
                let mut g_sum = 0u64;
                let mut b_sum = 0u64;
                let mut a_sum = 0u64;
                let mut count = 0u64;

                for sy in y0..y_end {
                    let row = (sy * sw) as usize;
                    for sx in x0..x_end {
                        let idx = (row + sx as usize) * 4;
                        r_sum += src[idx] as u64;
                        g_sum += src[idx + 1] as u64;
                        b_sum += src[idx + 2] as u64;
                        a_sum += src[idx + 3] as u64;
                        count += 1;
                    }
                }
                let out_idx = ((dy * dw + dx) as usize) * 4;
                out[out_idx] = (r_sum / count) as u8;
                out[out_idx + 1] = (g_sum / count) as u8;
                out[out_idx + 2] = (b_sum / count) as u8;
                out[out_idx + 3] = (a_sum / count) as u8;
            }
        }
    } else {
        // Bilinear interpolation for mixed/upscale targets.
        for dy in 0..dst_h {
            let gy = if dst_h == 1 {
                0.0
            } else {
                (dy as f32) * ((src_h - 1) as f32) / ((dst_h - 1) as f32)
            };
            let y0 = gy.floor() as usize;
            let y1 = (y0 + 1).min(src_h as usize - 1);
            let fy = gy - y0 as f32;

            for dx in 0..dst_w {
                let gx = if dst_w == 1 {
                    0.0
                } else {
                    (dx as f32) * ((src_w - 1) as f32) / ((dst_w - 1) as f32)
                };
                let x0 = gx.floor() as usize;
                let x1 = (x0 + 1).min(src_w as usize - 1);
                let fx = gx - x0 as f32;

                let i00 = (y0 * src_w as usize + x0) * 4;
                let i10 = (y0 * src_w as usize + x1) * 4;
                let i01 = (y1 * src_w as usize + x0) * 4;
                let i11 = (y1 * src_w as usize + x1) * 4;
                let out_idx = (dy as usize * dst_w as usize + dx as usize) * 4;

                for c in 0..4 {
                    let top = src[i00 + c] as f32 * (1.0 - fx) + src[i10 + c] as f32 * fx;
                    let bot = src[i01 + c] as f32 * (1.0 - fx) + src[i11 + c] as f32 * fx;
                    let val = top * (1.0 - fy) + bot * fy;
                    out[out_idx + c] = val.round().clamp(0.0, 255.0) as u8;
                }
            }
        }
    }

    Some(out)
}

/// Computes a 64-bit perceptual difference hash (`dhash64`) on an RGBA8888 image
/// by downscaling to `9x8` luminance and comparing adjacent horizontal pixels.
pub fn dhash64_rgba(src: &[u8], src_w: u32, src_h: u32) -> Option<u64> {
    let thumb = generate_thumbnail_rgba(src, src_w, src_h, 9, 8)?;
    let mut hash = 0u64;
    let mut bit = 0u32;
    for y in 0..8usize {
        for x in 0..8usize {
            let l0 = luma_at(&thumb, y * 9 + x);
            let l1 = luma_at(&thumb, y * 9 + x + 1);
            if l0 > l1 {
                hash |= 1u64 << bit;
            }
            bit += 1;
        }
    }
    Some(hash)
}

/// Hamming distance between two perceptual hashes (0 = identical, <= 6 = near-duplicate).
pub const fn hamming_distance(a: u64, b: u64) -> u32 {
    (a ^ b).count_ones()
}

#[inline]
fn luma_at(rgba: &[u8], pixel_index: usize) -> u32 {
    let i = pixel_index * 4;
    let r = rgba[i] as u32;
    let g = rgba[i + 1] as u32;
    let b = rgba[i + 2] as u32;
    // Integer BT.601 approximation.
    (r * 299 + g * 587 + b * 114) / 1000
}

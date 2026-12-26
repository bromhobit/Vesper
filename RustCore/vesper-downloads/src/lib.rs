//! Bounded priority download queue, safe filename sanitization, SHA-256 integrity
//! verification, and resumable chunk state tracker.

use vesper_core::sha256_hex;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DownloadTask {
    pub item_id: u64,
    pub safe_filename: String,
    pub expected_bytes: u64,
    pub priority: u8,
}

#[derive(Debug)]
pub struct DownloadQueue {
    tasks: Vec<DownloadTask>,
    capacity: usize,
}

impl DownloadQueue {
    pub fn new(capacity: usize) -> Self {
        Self {
            tasks: Vec::new(),
            capacity: capacity.max(1),
        }
    }

    pub fn enqueue(&mut self, item_id: u64, raw_name: &str, expected_bytes: u64, priority: u8) -> bool {
        if self.tasks.len() >= self.capacity || self.tasks.iter().any(|t| t.item_id == item_id) {
            return false;
        }
        let safe_filename = sanitize_filename(raw_name);
        self.tasks.push(DownloadTask {
            item_id,
            safe_filename,
            expected_bytes,
            priority,
        });
        self.tasks.sort_by(|a, b| b.priority.cmp(&a.priority).then_with(|| a.item_id.cmp(&b.item_id)));
        true
    }

    pub fn cancel(&mut self, item_id: u64) -> bool {
        if let Some(pos) = self.tasks.iter().position(|t| t.item_id == item_id) {
            self.tasks.remove(pos);
            true
        } else {
            false
        }
    }

    pub fn pop_next(&mut self) -> Option<DownloadTask> {
        if self.tasks.is_empty() {
            None
        } else {
            Some(self.tasks.remove(0))
        }
    }

    pub fn pending_count(&self) -> usize {
        self.tasks.len()
    }
}

/// Resumable chunk state tracker for large media/document downloads.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResumableDownload {
    pub item_id: u64,
    pub safe_filename: String,
    pub total_bytes: u64,
    pub chunk_size: u64,
    pub expected_sha256_hex: Option<String>,
    completed: Vec<bool>,
}

impl ResumableDownload {
    pub fn new(
        item_id: u64,
        raw_filename: &str,
        total_bytes: u64,
        chunk_size: u64,
        expected_sha256_hex: Option<String>,
    ) -> Self {
        let cs = chunk_size.max(1);
        let chunk_count = if total_bytes == 0 {
            0
        } else {
            total_bytes.div_ceil(cs) as usize
        };
        Self {
            item_id,
            safe_filename: sanitize_filename(raw_filename),
            total_bytes,
            chunk_size: cs,
            expected_sha256_hex: expected_sha256_hex.map(|s| s.trim().to_ascii_lowercase()),
            completed: vec![false; chunk_count],
        }
    }

    pub fn chunk_count(&self) -> usize {
        self.completed.len()
    }

    pub fn mark_chunk_complete(&mut self, index: usize) -> bool {
        if let Some(slot) = self.completed.get_mut(index) {
            *slot = true;
            true
        } else {
            false
        }
    }

    pub fn next_missing_chunk(&self) -> Option<usize> {
        self.completed.iter().position(|&done| !done)
    }

    pub fn is_complete(&self) -> bool {
        self.completed.iter().all(|&done| done)
    }

    pub fn progress_percent(&self) -> u8 {
        if self.completed.is_empty() {
            return 100;
        }
        let done = self.completed.iter().filter(|&&d| d).count();
        ((done * 100) / self.completed.len()) as u8
    }

    /// Verifies assembled file bytes match `total_bytes` and optional `expected_sha256_hex`.
    pub fn verify_assembled(&self, data: &[u8]) -> bool {
        if !self.is_complete() || (data.len() as u64) != self.total_bytes {
            return false;
        }
        if let Some(ref expected) = self.expected_sha256_hex {
            verify_sha256(data, expected)
        } else {
            true
        }
    }
}

/// Constant-style lowercase hex comparison of SHA-256 integrity digest.
pub fn verify_sha256(data: &[u8], expected_hex: &str) -> bool {
    let expected = expected_hex.trim().to_ascii_lowercase();
    if expected.len() != 64 || !expected.bytes().all(|b| b.is_ascii_hexdigit()) {
        return false;
    }
    let actual = sha256_hex(data);
    actual
        .bytes()
        .zip(expected.bytes())
        .fold(0u8, |acc, (a, b)| acc | (a ^ b))
        == 0
}

pub fn sanitize_filename(raw: &str) -> String {
    let base = raw.rsplit(['/', '\\']).next().unwrap_or(raw);
    let cleaned: String = base
        .chars()
        .filter(|c| {
            !c.is_control()
                && *c != '/'
                && *c != '\\'
                && !matches!(
                    *c,
                    '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}' | '\u{200E}' | '\u{200F}' | '\u{061C}'
                )
        })
        .take(128)
        .collect();
    let trimmed = cleaned.trim_matches(|c| c == ' ' || c == '.');
    let stem = trimmed.split('.').next().unwrap_or("").to_ascii_uppercase();
    let is_reserved = matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL"
            | "COM1" | "COM2" | "COM3" | "COM4"
            | "LPT1" | "LPT2" | "LPT3" | "LPT4"
    );
    if trimmed.is_empty() || is_reserved {
        "download.bin".to_string()
    } else {
        trimmed.to_string()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn orders_by_priority_and_sanitizes_traversal_bidi_and_reserved() {
        let mut q = DownloadQueue::new(4);
        assert!(q.enqueue(1, "../../etc/passwd", 100, 1));
        assert!(q.enqueue(2, "video.mp4", 200, 9));
        let top = q.pop_next().unwrap();
        assert_eq!(top.item_id, 2);
        let second = q.pop_next().unwrap();
        assert_eq!(second.safe_filename, "passwd");
        assert_eq!(sanitize_filename(".."), "download.bin");
        assert_eq!(sanitize_filename("C:\\Windows\\System32\\cmd.exe"), "cmd.exe");
        assert_eq!(sanitize_filename("photo\u{202E}gpj.exe"), "photogpj.exe");
        assert_eq!(sanitize_filename("CON.txt"), "download.bin");
        assert_eq!(sanitize_filename("NUL"), "download.bin");
        assert_eq!(sanitize_filename("  ...  "), "download.bin");
    }

    #[test]
    fn resumable_download_tracks_chunks_and_verifies_sha256() {
        let payload = b"abc";
        let expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
        let mut dl = ResumableDownload::new(
            7,
            "../report.pdf",
            payload.len() as u64,
            2,
            Some(expected.to_string()),
        );
        assert_eq!(dl.safe_filename, "report.pdf");
        assert_eq!(dl.chunk_count(), 2);
        assert_eq!(dl.next_missing_chunk(), Some(0));
        assert_eq!(dl.progress_percent(), 0);
        assert!(!dl.verify_assembled(payload));

        assert!(dl.mark_chunk_complete(0));
        assert_eq!(dl.next_missing_chunk(), Some(1));
        assert_eq!(dl.progress_percent(), 50);
        assert!(!dl.mark_chunk_complete(9)); // out of bounds rejected

        assert!(dl.mark_chunk_complete(1));
        assert!(dl.is_complete());
        assert_eq!(dl.progress_percent(), 100);
        assert!(dl.verify_assembled(payload));
        assert!(!dl.verify_assembled(b"abd"));
        assert!(!verify_sha256(payload, "not-a-sha256"));
    }
}

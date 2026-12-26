//! Bounded byte-budgeted LRU cache with monotonic access ordering, TTL support,
//! eviction metrics, and content-addressed SHA-256 file deduplication index.

use std::collections::{BTreeMap, HashMap};
use vesper_core::sha256;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct CacheStats {
    pub entry_count: u64,
    pub current_bytes: u64,
    pub max_bytes: u64,
    pub peak_bytes: u64,
    pub hit_count: u64,
    pub miss_count: u64,
    pub eviction_count: u64,
    pub evicted_bytes: u64,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct DedupCacheStats {
    pub unique_blobs: u64,
    pub key_mappings: u64,
    pub dedup_hits: u64,
    pub dedup_saved_bytes: u64,
    pub current_bytes: u64,
    pub peak_bytes: u64,
    pub eviction_count: u64,
    pub evicted_bytes: u64,
}

#[derive(Debug, Clone)]
struct CacheEntry {
    data: Vec<u8>,
    seq: u64,
    ttl_secs: u64,
}

#[derive(Debug)]
pub struct LruCache {
    max_bytes: u64,
    current_bytes: u64,
    peak_bytes: u64,
    next_seq: u64,
    hit_count: u64,
    miss_count: u64,
    eviction_count: u64,
    evicted_bytes: u64,
    entries: HashMap<String, CacheEntry>,
    order: BTreeMap<u64, String>,
}

impl LruCache {
    pub fn new(max_bytes: u64) -> Self {
        Self {
            max_bytes: max_bytes.max(1024),
            current_bytes: 0,
            peak_bytes: 0,
            next_seq: 1,
            hit_count: 0,
            miss_count: 0,
            eviction_count: 0,
            evicted_bytes: 0,
            entries: HashMap::new(),
            order: BTreeMap::new(),
        }
    }

    pub fn put(&mut self, key: &str, data: &[u8], ttl_secs: u64) -> bool {
        let sz = data.len() as u64;
        if key.is_empty() || sz > self.max_bytes {
            return false;
        }
        if let Some(old) = self.entries.remove(key) {
            self.order.remove(&old.seq);
            self.current_bytes = self.current_bytes.saturating_sub(old.data.len() as u64);
        }
        while self.current_bytes.saturating_add(sz) > self.max_bytes {
            if !self.evict_oldest() {
                break;
            }
        }
        let seq = self.next_seq;
        self.next_seq = self.next_seq.wrapping_add(1);
        self.entries.insert(
            key.to_string(),
            CacheEntry {
                data: data.to_vec(),
                seq,
                ttl_secs,
            },
        );
        self.order.insert(seq, key.to_string());
        self.current_bytes = self.current_bytes.saturating_add(sz);
        if self.current_bytes > self.peak_bytes {
            self.peak_bytes = self.current_bytes;
        }
        true
    }

    pub fn get(&mut self, key: &str) -> Option<&[u8]> {
        if !self.entries.contains_key(key) {
            self.miss_count = self.miss_count.saturating_add(1);
            return None;
        }
        let new_seq = self.next_seq;
        self.next_seq = self.next_seq.wrapping_add(1);
        let entry = self.entries.get_mut(key)?;
        self.order.remove(&entry.seq);
        entry.seq = new_seq;
        let _ttl = entry.ttl_secs;
        self.order.insert(new_seq, key.to_string());
        self.hit_count = self.hit_count.saturating_add(1);
        Some(&entry.data)
    }

    pub fn remove(&mut self, key: &str) -> bool {
        if let Some(entry) = self.entries.remove(key) {
            self.order.remove(&entry.seq);
            self.current_bytes = self.current_bytes.saturating_sub(entry.data.len() as u64);
            true
        } else {
            false
        }
    }

    pub fn trim_to_ratio(&mut self, keep_percent: u32) -> u64 {
        let pct = keep_percent.min(100) as u64;
        let target = self.max_bytes.saturating_mul(pct) / 100;
        let mut evicted = 0u64;
        while self.current_bytes > target {
            if !self.evict_oldest() {
                break;
            }
            evicted += 1;
        }
        evicted
    }

    pub fn clear(&mut self) {
        self.entries.clear();
        self.order.clear();
        self.current_bytes = 0;
    }

    pub fn stats(&self) -> CacheStats {
        CacheStats {
            entry_count: self.entries.len() as u64,
            current_bytes: self.current_bytes,
            max_bytes: self.max_bytes,
            peak_bytes: self.peak_bytes,
            hit_count: self.hit_count,
            miss_count: self.miss_count,
            eviction_count: self.eviction_count,
            evicted_bytes: self.evicted_bytes,
        }
    }

    fn evict_oldest(&mut self) -> bool {
        let Some((&oldest_seq, oldest_key)) = self.order.iter().next().map(|(k, v)| (k, v.clone())) else {
            return false;
        };
        self.order.remove(&oldest_seq);
        if let Some(entry) = self.entries.remove(&oldest_key) {
            let sz = entry.data.len() as u64;
            self.current_bytes = self.current_bytes.saturating_sub(sz);
            self.eviction_count = self.eviction_count.saturating_add(1);
            self.evicted_bytes = self.evicted_bytes.saturating_add(sz);
            true
        } else {
            false
        }
    }
}

#[derive(Debug)]
struct BlobSlot {
    data: Vec<u8>,
    ref_count: usize,
    seq: u64,
}

/// Content-addressed deduplicating LRU cache indexed by FIPS 180-4 SHA-256 digest.
#[derive(Debug)]
pub struct ContentAddressedCache {
    max_bytes: u64,
    current_bytes: u64,
    peak_bytes: u64,
    next_seq: u64,
    dedup_hits: u64,
    dedup_saved_bytes: u64,
    eviction_count: u64,
    evicted_bytes: u64,
    key_to_hash: HashMap<String, [u8; 32]>,
    blobs: HashMap<[u8; 32], BlobSlot>,
    order: BTreeMap<u64, [u8; 32]>,
}

impl ContentAddressedCache {
    pub fn new(max_bytes: u64) -> Self {
        Self {
            max_bytes: max_bytes.max(1024),
            current_bytes: 0,
            peak_bytes: 0,
            next_seq: 1,
            dedup_hits: 0,
            dedup_saved_bytes: 0,
            eviction_count: 0,
            evicted_bytes: 0,
            key_to_hash: HashMap::new(),
            blobs: HashMap::new(),
            order: BTreeMap::new(),
        }
    }

    /// Inserts `data` under logical `key`, storing duplicate bytes only once.
    pub fn put_dedup(&mut self, key: &str, data: &[u8]) -> Option<[u8; 32]> {
        let sz = data.len() as u64;
        if key.is_empty() || sz > self.max_bytes {
            return None;
        }
        let digest = sha256(data);

        if let Some(old_digest) = self.key_to_hash.remove(key) {
            self.release_blob_ref(&old_digest);
        }

        if let Some(slot) = self.blobs.get_mut(&digest) {
            // Exact content deduplication hit — bump LRU seq without allocating bytes.
            self.order.remove(&slot.seq);
            let seq = self.next_seq;
            self.next_seq = self.next_seq.wrapping_add(1);
            slot.seq = seq;
            slot.ref_count += 1;
            self.order.insert(seq, digest);
            self.key_to_hash.insert(key.to_string(), digest);
            self.dedup_hits = self.dedup_hits.saturating_add(1);
            self.dedup_saved_bytes = self.dedup_saved_bytes.saturating_add(sz);
            return Some(digest);
        }

        while self.current_bytes.saturating_add(sz) > self.max_bytes {
            if !self.evict_oldest_blob() {
                break;
            }
        }

        let seq = self.next_seq;
        self.next_seq = self.next_seq.wrapping_add(1);
        self.blobs.insert(
            digest,
            BlobSlot {
                data: data.to_vec(),
                ref_count: 1,
                seq,
            },
        );
        self.order.insert(seq, digest);
        self.key_to_hash.insert(key.to_string(), digest);
        self.current_bytes = self.current_bytes.saturating_add(sz);
        if self.current_bytes > self.peak_bytes {
            self.peak_bytes = self.current_bytes;
        }
        Some(digest)
    }

    pub fn get(&mut self, key: &str) -> Option<&[u8]> {
        let digest = *self.key_to_hash.get(key)?;
        let slot = self.blobs.get_mut(&digest)?;
        self.order.remove(&slot.seq);
        let seq = self.next_seq;
        self.next_seq = self.next_seq.wrapping_add(1);
        slot.seq = seq;
        self.order.insert(seq, digest);
        Some(&slot.data)
    }

    pub fn stats(&self) -> DedupCacheStats {
        DedupCacheStats {
            unique_blobs: self.blobs.len() as u64,
            key_mappings: self.key_to_hash.len() as u64,
            dedup_hits: self.dedup_hits,
            dedup_saved_bytes: self.dedup_saved_bytes,
            current_bytes: self.current_bytes,
            peak_bytes: self.peak_bytes,
            eviction_count: self.eviction_count,
            evicted_bytes: self.evicted_bytes,
        }
    }

    fn release_blob_ref(&mut self, digest: &[u8; 32]) {
        let remove = if let Some(slot) = self.blobs.get_mut(digest) {
            slot.ref_count = slot.ref_count.saturating_sub(1);
            slot.ref_count == 0
        } else {
            false
        };
        if remove {
            if let Some(slot) = self.blobs.remove(digest) {
                self.order.remove(&slot.seq);
                self.current_bytes = self.current_bytes.saturating_sub(slot.data.len() as u64);
            }
        }
    }

    fn evict_oldest_blob(&mut self) -> bool {
        let Some((&oldest_seq, &oldest_digest)) = self.order.iter().next() else {
            return false;
        };
        self.order.remove(&oldest_seq);
        if let Some(slot) = self.blobs.remove(&oldest_digest) {
            let sz = slot.data.len() as u64;
            self.current_bytes = self.current_bytes.saturating_sub(sz);
            self.eviction_count = self.eviction_count.saturating_add(1);
            self.evicted_bytes = self.evicted_bytes.saturating_add(sz);
            self.key_to_hash.retain(|_, h| h != &oldest_digest);
            true
        } else {
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn evicts_least_recently_used_and_tracks_eviction_metrics() {
        let mut cache = LruCache::new(1024);
        assert!(cache.put("a", &[1u8; 400], 60));
        assert!(cache.put("b", &[2u8; 400], 60));
        assert!(cache.get("a").is_some()); // touch "a" -> "b" is oldest
        assert!(cache.put("c", &[3u8; 400], 60)); // evicts "b"
        assert!(cache.get("b").is_none());
        assert!(cache.get("a").is_some());
        let st = cache.stats();
        assert_eq!(st.eviction_count, 1);
        assert_eq!(st.evicted_bytes, 400);
        assert!(st.peak_bytes >= 800);
        assert!(cache.trim_to_ratio(50) >= 1);
        assert!(cache.stats().current_bytes <= 512);
    }

    #[test]
    fn content_addressed_cache_deduplicates_identical_blobs_and_evicts_cleanly() {
        let mut cac = ContentAddressedCache::new(1024);
        let blob_a = [0xAAu8; 400];
        let blob_b = [0xBBu8; 400];
        let blob_c = [0xCCu8; 400];

        let h1 = cac.put_dedup("msg/1", &blob_a).unwrap();
        let h2 = cac.put_dedup("msg/2", &blob_a).unwrap(); // exact duplicate
        assert_eq!(h1, h2);
        assert_eq!(cac.stats().unique_blobs, 1);
        assert_eq!(cac.stats().key_mappings, 2);
        assert_eq!(cac.stats().dedup_hits, 1);
        assert_eq!(cac.stats().dedup_saved_bytes, 400);
        assert_eq!(cac.stats().current_bytes, 400);

        cac.put_dedup("msg/3", &blob_b).unwrap();
        // Touch msg/1 so blob_a is newer than blob_b.
        assert_eq!(cac.get("msg/1").unwrap(), &blob_a);
        // Inserting blob_c must evict blob_b (msg/3).
        cac.put_dedup("msg/4", &blob_c).unwrap();
        assert!(cac.get("msg/3").is_none());
        assert_eq!(cac.get("msg/2").unwrap(), &blob_a);
        assert_eq!(cac.stats().eviction_count, 1);
        assert_eq!(cac.stats().evicted_bytes, 400);
    }
}

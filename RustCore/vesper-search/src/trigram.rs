//! Fast trigram + inverted-token search index supporting substring, date-range,
//! sender-ID, and media-type filtering with incremental add/remove/update.

use std::collections::{HashMap, HashSet};

/// Optional media attachment kind stored alongside indexed messages.
#[repr(u8)]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum MessageMediaType {
    None = 0,
    Photo = 1,
    Video = 2,
    Voice = 3,
    Document = 4,
    Audio = 5,
    Animation = 6,
}

#[derive(Debug, Clone)]
pub struct IndexedRecord {
    pub message_id: u64,
    pub chat_id: i64,
    pub sender_id: i64,
    pub timestamp_unix: i64,
    pub media_type: MessageMediaType,
    pub text: String,
}

#[derive(Debug, Clone, Default)]
pub struct TrigramQuery {
    pub substring: String,
    pub chat_id: Option<i64>,
    pub sender_id: Option<i64>,
    pub date_from: Option<i64>,
    pub date_to: Option<i64>,
    pub media_type: Option<MessageMediaType>,
    pub max_hits: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TrigramHit {
    pub message_id: u64,
    pub chat_id: i64,
    pub sender_id: i64,
    pub timestamp_unix: i64,
}

#[derive(Debug)]
struct TrigramEntry {
    record: IndexedRecord,
    text_lower: String,
    trigrams: Vec<[char; 3]>,
}

/// Incremental trigram index for fast substring search over Postbox-adjacent messages.
#[derive(Debug, Default)]
pub struct TrigramIndex {
    entries: HashMap<u64, TrigramEntry>,
    postings: HashMap<[char; 3], HashSet<u64>>,
    max_entries: usize,
}

impl TrigramIndex {
    pub fn new(max_entries: usize) -> Self {
        Self {
            entries: HashMap::new(),
            postings: HashMap::new(),
            max_entries: max_entries.max(16),
        }
    }

    pub fn upsert(&mut self, record: IndexedRecord) -> bool {
        if self.entries.len() >= self.max_entries && !self.entries.contains_key(&record.message_id) {
            return false;
        }
        self.remove(record.message_id);
        let text_lower = record.text.to_lowercase();
        let trigrams = extract_trigrams(&text_lower);
        let id = record.message_id;
        for &tg in &trigrams {
            self.postings.entry(tg).or_default().insert(id);
        }
        self.entries.insert(
            id,
            TrigramEntry {
                record,
                text_lower,
                trigrams,
            },
        );
        true
    }

    pub fn remove(&mut self, message_id: u64) -> bool {
        let Some(old) = self.entries.remove(&message_id) else {
            return false;
        };
        for tg in old.trigrams {
            if let Some(set) = self.postings.get_mut(&tg) {
                set.remove(&message_id);
                if set.is_empty() {
                    self.postings.remove(&tg);
                }
            }
        }
        true
    }

    pub fn query(&self, q: &TrigramQuery) -> Vec<TrigramHit> {
        if q.max_hits == 0 {
            return Vec::new();
        }
        let needle = q.substring.trim().to_lowercase();
        let needle_tgs = extract_trigrams(&needle);

        // Candidate generation: intersect postings from rarest trigram first.
        let candidates: Vec<u64> = if needle_tgs.is_empty() {
            self.entries.keys().copied().collect()
        } else {
            let mut lists: Vec<&HashSet<u64>> = Vec::with_capacity(needle_tgs.len());
            for tg in &needle_tgs {
                match self.postings.get(tg) {
                    Some(set) => lists.push(set),
                    None => return Vec::new(),
                }
            }
            lists.sort_by_key(|s| s.len());
            let first = lists[0];
            let rest = &lists[1..];
            first
                .iter()
                .copied()
                .filter(|id| rest.iter().all(|s| s.contains(id)))
                .collect()
        };

        let mut hits = Vec::new();
        for id in candidates {
            let Some(e) = self.entries.get(&id) else {
                continue;
            };
            if let Some(cid) = q.chat_id {
                if e.record.chat_id != cid {
                    continue;
                }
            }
            if let Some(sid) = q.sender_id {
                if e.record.sender_id != sid {
                    continue;
                }
            }
            if let Some(from) = q.date_from {
                if e.record.timestamp_unix < from {
                    continue;
                }
            }
            if let Some(to) = q.date_to {
                if e.record.timestamp_unix > to {
                    continue;
                }
            }
            if let Some(mt) = q.media_type {
                if e.record.media_type != mt {
                    continue;
                }
            }
            if !needle.is_empty() && !e.text_lower.contains(&needle) {
                continue;
            }
            hits.push(TrigramHit {
                message_id: e.record.message_id,
                chat_id: e.record.chat_id,
                sender_id: e.record.sender_id,
                timestamp_unix: e.record.timestamp_unix,
            });
        }

        hits.sort_by(|a, b| {
            b.timestamp_unix
                .cmp(&a.timestamp_unix)
                .then_with(|| b.message_id.cmp(&a.message_id))
        });
        hits.truncate(q.max_hits);
        hits
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

pub fn extract_trigrams(text_lower: &str) -> Vec<[char; 3]> {
    let chars: Vec<char> = text_lower.chars().collect();
    if chars.len() < 3 {
        return Vec::new();
    }
    let mut set = HashSet::with_capacity(chars.len());
    for w in chars.windows(3) {
        set.insert([w[0], w[1], w[2]]);
    }
    set.into_iter().collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn brute_force_oracle(records: &[IndexedRecord], q: &TrigramQuery) -> Vec<TrigramHit> {
        let needle = q.substring.trim().to_lowercase();
        let mut hits: Vec<TrigramHit> = records
            .iter()
            .filter(|r| {
                q.chat_id.map_or(true, |c| r.chat_id == c)
                    && q.sender_id.map_or(true, |s| r.sender_id == s)
                    && q.date_from.map_or(true, |f| r.timestamp_unix >= f)
                    && q.date_to.map_or(true, |t| r.timestamp_unix <= t)
                    && q.media_type.map_or(true, |m| r.media_type == m)
                    && (needle.is_empty() || r.text.to_lowercase().contains(&needle))
            })
            .map(|r| TrigramHit {
                message_id: r.message_id,
                chat_id: r.chat_id,
                sender_id: r.sender_id,
                timestamp_unix: r.timestamp_unix,
            })
            .collect();
        hits.sort_by(|a, b| {
            b.timestamp_unix
                .cmp(&a.timestamp_unix)
                .then_with(|| b.message_id.cmp(&a.message_id))
        });
        hits.truncate(q.max_hits);
        hits
    }

    #[test]
    fn differential_parity_with_bruteforce_across_upsert_update_remove() {
        let mut oracle = vec![
            IndexedRecord { message_id: 1, chat_id: 10, sender_id: 100, timestamp_unix: 1000, media_type: MessageMediaType::Photo, text: "Привет Vesper! Быстрый поиск по сообщениям".into() },
            IndexedRecord { message_id: 2, chat_id: 10, sender_id: 101, timestamp_unix: 1100, media_type: MessageMediaType::Video, text: "Security audit: zero WebKit verified!".into() },
            IndexedRecord { message_id: 3, chat_id: 20, sender_id: 100, timestamp_unix: 1200, media_type: MessageMediaType::Document, text: "Vesper Rust trigram substring index".into() },
            IndexedRecord { message_id: 4, chat_id: 10, sender_id: 100, timestamp_unix: 1300, media_type: MessageMediaType::Voice, text: "Аудиозаметка про производительность A13".into() },
            IndexedRecord { message_id: 5, chat_id: 20, sender_id: 102, timestamp_unix: 1400, media_type: MessageMediaType::None, text: "ok".into() },
        ];

        let mut idx = TrigramIndex::new(1000);
        for r in &oracle {
            assert!(idx.upsert(r.clone()));
        }

        // Update #2 and remove #4 in both oracle and index.
        let updated_2 = IndexedRecord {
            message_id: 2,
            chat_id: 10,
            sender_id: 100,
            timestamp_unix: 1500,
            media_type: MessageMediaType::Photo,
            text: "Обновлённый Vesper поиск без WebKit".into(),
        };
        oracle.retain(|r| r.message_id != 2 && r.message_id != 4);
        oracle.push(updated_2.clone());
        assert!(idx.upsert(updated_2));
        assert!(idx.remove(4));

        let queries = [
            TrigramQuery { substring: "пои".into(), max_hits: 10, ..Default::default() },
            TrigramQuery { substring: "vesp".into(), chat_id: Some(10), sender_id: Some(100), media_type: Some(MessageMediaType::Photo), max_hits: 10, ..Default::default() },
            TrigramQuery { substring: "ok".into(), max_hits: 10, ..Default::default() },
            TrigramQuery { substring: "".into(), date_from: Some(1150), date_to: Some(1500), max_hits: 10, ..Default::default() },
            TrigramQuery { substring: "trigram".into(), max_hits: 10, ..Default::default() },
        ];

        for q in &queries {
            assert_eq!(idx.query(q), brute_force_oracle(&oracle, q), "mismatch for {:?}", q);
        }
    }
}

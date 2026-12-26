//! Fast local inverted-index search engine supporting UTF-8 Cyrillic & Latin tokens,
//! multi-chat filters, date-range bounds, and sender filters.

pub mod trigram;
pub use trigram::{extract_trigrams, IndexedRecord, MessageMediaType, TrigramHit, TrigramIndex, TrigramQuery};

use std::collections::{HashMap, HashSet};

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SearchHit {
    pub message_id: u64,
    pub chat_id: i64,
    pub timestamp_unix: i64,
    pub score: f32,
}

#[derive(Debug, Clone, Default)]
pub struct SearchQuery {
    pub text: String,
    pub chat_ids: Option<Vec<i64>>,
    pub date_from: Option<i64>,
    pub date_to: Option<i64>,
    pub sender: Option<String>,
    pub max_hits: usize,
}

#[derive(Debug, Clone)]
struct DocMeta {
    chat_id: i64,
    timestamp_unix: i64,
    sender_lower: String,
    tokens: Vec<String>,
}

#[derive(Debug, Default)]
pub struct SearchIndex {
    docs: HashMap<u64, DocMeta>,
    postings: HashMap<String, HashSet<u64>>,
    max_docs: usize,
}

impl SearchIndex {
    pub fn new(max_docs: usize) -> Self {
        Self {
            docs: HashMap::new(),
            postings: HashMap::new(),
            max_docs: max_docs.max(16),
        }
    }

    pub fn index_message(&mut self, message_id: u64, chat_id: i64, timestamp_unix: i64, text: &str) -> bool {
        self.index_message_with_sender(message_id, chat_id, timestamp_unix, "", text)
    }

    pub fn index_message_with_sender(
        &mut self,
        message_id: u64,
        chat_id: i64,
        timestamp_unix: i64,
        sender: &str,
        text: &str,
    ) -> bool {
        if self.docs.len() >= self.max_docs && !self.docs.contains_key(&message_id) {
            return false;
        }
        self.remove_message(message_id);
        let tokens = tokenize(text);
        for tok in &tokens {
            self.postings.entry(tok.clone()).or_default().insert(message_id);
        }
        self.docs.insert(
            message_id,
            DocMeta {
                chat_id,
                timestamp_unix,
                sender_lower: sender.trim().to_lowercase(),
                tokens,
            },
        );
        true
    }

    pub fn remove_message(&mut self, message_id: u64) -> bool {
        let Some(meta) = self.docs.remove(&message_id) else {
            return false;
        };
        for tok in meta.tokens {
            if let Some(set) = self.postings.get_mut(&tok) {
                set.remove(&message_id);
                if set.is_empty() {
                    self.postings.remove(&tok);
                }
            }
        }
        true
    }

    pub fn query(&self, raw_query: &str, chat_filter: Option<i64>, max_hits: usize) -> Vec<SearchHit> {
        let q = SearchQuery {
            text: raw_query.to_string(),
            chat_ids: chat_filter.map(|c| vec![c]),
            date_from: None,
            date_to: None,
            sender: None,
            max_hits,
        };
        self.search(&q)
    }

    /// Advanced search supporting multi-chat, inclusive date range, and sender filters.
    pub fn search(&self, q: &SearchQuery) -> Vec<SearchHit> {
        let qtokens = tokenize(&q.text);
        if qtokens.is_empty() || q.max_hits == 0 {
            return Vec::new();
        }
        let sender_filter = q
            .sender
            .as_deref()
            .map(|s| s.trim().to_lowercase())
            .filter(|s| !s.is_empty());

        let mut scores: HashMap<u64, f32> = HashMap::new();
        for qt in &qtokens {
            if let Some(ids) = self.postings.get(qt) {
                for &id in ids {
                    *scores.entry(id).or_insert(0.0) += 1.0;
                }
            }
        }

        let mut hits = Vec::new();
        for (id, matched) in scores {
            let Some(meta) = self.docs.get(&id) else {
                continue;
            };
            if let Some(ref allowed_chats) = q.chat_ids {
                if !allowed_chats.contains(&meta.chat_id) {
                    continue;
                }
            }
            if let Some(from) = q.date_from {
                if meta.timestamp_unix < from {
                    continue;
                }
            }
            if let Some(to) = q.date_to {
                if meta.timestamp_unix > to {
                    continue;
                }
            }
            if let Some(ref sf) = sender_filter {
                if meta.sender_lower != *sf {
                    continue;
                }
            }
            let score = matched / (qtokens.len() as f32);
            hits.push(SearchHit {
                message_id: id,
                chat_id: meta.chat_id,
                timestamp_unix: meta.timestamp_unix,
                score,
            });
        }

        hits.sort_by(|a, b| {
            b.score
                .partial_cmp(&a.score)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| b.timestamp_unix.cmp(&a.timestamp_unix))
                .then_with(|| b.message_id.cmp(&a.message_id))
        });
        hits.truncate(q.max_hits);
        hits
    }

    pub fn len(&self) -> usize {
        self.docs.len()
    }

    pub fn is_empty(&self) -> bool {
        self.docs.is_empty()
    }
}

pub fn tokenize(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    for ch in text.chars() {
        if ch.is_alphanumeric() {
            for lc in ch.to_lowercase() {
                cur.push(lc);
            }
        } else if !cur.is_empty() {
            if cur.chars().count() >= 2 {
                out.push(std::mem::take(&mut cur));
            } else {
                cur.clear();
            }
        }
    }
    if cur.chars().count() >= 2 {
        out.push(cur);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn searches_cyrillic_and_latin_with_chat_filter() {
        let mut idx = SearchIndex::new(1000);
        idx.index_message(1, 10, 100, "Привет мир Vesper клиент");
        idx.index_message(2, 20, 200, "Другой чат Vesper безопасность");
        let all = idx.query("vesper", None, 10);
        assert_eq!(all.len(), 2);
        assert_eq!(all[0].message_id, 2); // newer timestamp first on tie
        let ru = idx.query("привет", Some(10), 10);
        assert_eq!(ru.len(), 1);
        assert_eq!(ru[0].message_id, 1);
        assert!(idx.remove_message(1));
        assert!(idx.query("привет", None, 10).is_empty());
    }

    #[test]
    fn differential_check_multi_chat_date_range_and_sender() {
        let corpus: &[(u64, i64, i64, &str, &str)] = &[
            (1, 100, 1000, "Алиса", "Привет, тест Vesper защита"),
            (2, 200, 2000, "Bob", "Vesper SECURITY report ready"),
            (3, 300, 3000, "Алиса", "Отчёт безопасность готов Vesper"),
            (4, 200, 4000, "Алиса", "Новый Vesper поиск кириллица"),
            (5, 100, 5000, "Bob", "Unrelated message hello"),
        ];

        let mut idx = SearchIndex::new(1000);
        for &(id, chat, ts, sender, text) in corpus {
            assert!(idx.index_message_with_sender(id, chat, ts, sender, text));
        }

        let q = SearchQuery {
            text: "vesper безопасность".to_string(),
            chat_ids: Some(vec![200, 300]),
            date_from: Some(1500),
            date_to: Some(4500),
            sender: Some("алиса".to_string()),
            max_hits: 10,
        };

        // Reference brute-force linear scan.
        let qtoks = tokenize(&q.text);
        let mut expected: Vec<SearchHit> = corpus
            .iter()
            .filter(|&&(_, chat, ts, sender, _)| {
                q.chat_ids.as_ref().unwrap().contains(&chat)
                    && ts >= 1500
                    && ts <= 4500
                    && sender.to_lowercase() == "алиса"
            })
            .filter_map(|&(id, chat, ts, _, text)| {
                let dtoks: HashSet<String> = tokenize(text).into_iter().collect();
                let matched = qtoks.iter().filter(|t| dtoks.contains(*t)).count();
                if matched == 0 {
                    None
                } else {
                    Some(SearchHit {
                        message_id: id,
                        chat_id: chat,
                        timestamp_unix: ts,
                        score: matched as f32 / qtoks.len() as f32,
                    })
                }
            })
            .collect();
        expected.sort_by(|a, b| {
            b.score
                .partial_cmp(&a.score)
                .unwrap_or(std::cmp::Ordering::Equal)
                .then_with(|| b.timestamp_unix.cmp(&a.timestamp_unix))
                .then_with(|| b.message_id.cmp(&a.message_id))
        });

        let actual = idx.search(&q);
        assert_eq!(actual, expected);
        assert_eq!(actual[0].message_id, 3); // matches both "vesper" and "безопасность"
        assert_eq!(actual[1].message_id, 4); // matches "vesper" only
    }
}

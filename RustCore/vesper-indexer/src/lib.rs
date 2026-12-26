//! Cooperative batched background indexer with cancellation and queue backpressure.

use vesper_core::{BoundedQueue, CancelToken};
use vesper_search::SearchIndex;

#[derive(Debug, Clone)]
pub struct PendingDoc {
    pub message_id: u64,
    pub chat_id: i64,
    pub timestamp_unix: i64,
    pub text: String,
}

pub struct BatchIndexer {
    queue: BoundedQueue<PendingDoc>,
    batch_size: usize,
}

impl BatchIndexer {
    pub fn new(queue_capacity: usize, batch_size: usize) -> Self {
        Self {
            queue: BoundedQueue::new(queue_capacity),
            batch_size: batch_size.max(1),
        }
    }

    pub fn enqueue(&mut self, doc: PendingDoc) -> Result<(), PendingDoc> {
        self.queue.try_push(doc)
    }

    pub fn pending(&self) -> usize {
        self.queue.len()
    }

    pub fn process_batch(&mut self, index: &mut SearchIndex, cancel: &CancelToken) -> usize {
        let mut processed = 0usize;
        while processed < self.batch_size {
            if cancel.is_cancelled() {
                break;
            }
            let Some(doc) = self.queue.pop() else {
                break;
            };
            index.index_message(doc.message_id, doc.chat_id, doc.timestamp_unix, &doc.text);
            processed += 1;
        }
        processed
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn processes_bounded_batches_and_honors_cancel() {
        let mut idx = SearchIndex::new(100);
        let mut bi = BatchIndexer::new(4, 2);
        let tok = CancelToken::new();
        for i in 1..=3 {
            assert!(bi
                .enqueue(PendingDoc {
                    message_id: i,
                    chat_id: 1,
                    timestamp_unix: i as i64,
                    text: "vesper indexed message".to_string(),
                })
                .is_ok());
        }
        assert_eq!(bi.process_batch(&mut idx, &tok), 2);
        assert_eq!(bi.pending(), 1);
        tok.cancel();
        assert_eq!(bi.process_batch(&mut idx, &tok), 0);
    }
}

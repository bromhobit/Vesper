//! Honest host benchmark runner for Vesper RustCore crates.
//! Outputs measured timings strictly tagged as Linux x86_64 host measurements.

use std::time::Instant;
use vesper_cache::LruCache;
use vesper_export::{export_messages, ExportFormat, ExportMessage};
use vesper_search::SearchIndex;
use vesper_security::{redact_secrets, SecurityPolicy};
use vesper_storage::content_hash;

fn main() {
    println!("=== Vesper RustCore Host Benchmarks (Linux x86_64) ===");
    println!("NOTE: NOT iPhone 11 Pro / A13 Bionic device measurements.");

    // 1. Security link evaluation (100k iterations)
    let pol = SecurityPolicy::new();
    let urls = [
        "https://example.org/docs/guide",
        "https://sub.iosusclient.icu/ad",
        "https://xn--pple-43d.com/login",
        "https://user:pass@bank.example/",
        "javascript:alert(1)",
    ];
    let n_sec = 100_000usize;
    let t0 = Instant::now();
    let mut denied = 0u64;
    for i in 0..n_sec {
        let r = pol.evaluate_link(urls[i % urls.len()], true, true, true, 0);
        if r.decision == vesper_core::Decision::Deny {
            denied += 1;
        }
    }
    let dt_sec = t0.elapsed();
    println!(
        "security_eval_link: {} ops in {:.2} ms ({:.3} us/op, denied={})",
        n_sec,
        dt_sec.as_secs_f64() * 1000.0,
        dt_sec.as_secs_f64() * 1e6 / n_sec as f64,
        denied
    );

    // 2. Secret redaction (50k iterations)
    let sample = "GET https://api.example/x?token=secret123 api_hash=abcdef0123456789 Bearer xyz";
    let n_red = 50_000usize;
    let t1 = Instant::now();
    let mut red_total = 0u64;
    for _ in 0..n_red {
        let (_, c) = redact_secrets(sample);
        red_total += c;
    }
    let dt_red = t1.elapsed();
    println!(
        "security_redact_secrets: {} ops in {:.2} ms ({:.3} us/op, redactions={})",
        n_red,
        dt_red.as_secs_f64() * 1000.0,
        dt_red.as_secs_f64() * 1e6 / n_red as f64,
        red_total
    );

    // 3. LRU cache put/get (50k ops)
    let mut cache = LruCache::new(16 * 1024 * 1024);
    let payload = [0x42u8; 256];
    let n_cache = 50_000usize;
    let t2 = Instant::now();
    for i in 0..n_cache {
        let k = format!("k{i}");
        let _ = cache.put(&k, &payload, 300);
        let _ = cache.get(&k);
    }
    let dt_cache = t2.elapsed();
    println!(
        "cache_put_get_256b: {} pairs in {:.2} ms ({:.3} us/pair, evictions={})",
        n_cache,
        dt_cache.as_secs_f64() * 1000.0,
        dt_cache.as_secs_f64() * 1e6 / n_cache as f64,
        cache.stats().eviction_count
    );

    // 4. Search indexing + querying (10k docs, 1k queries)
    let mut idx = SearchIndex::new(20_000);
    let n_docs = 10_000usize;
    let t3 = Instant::now();
    for i in 0..n_docs {
        idx.index_message(
            i as u64,
            (i % 50) as i64,
            1_700_000_000 + i as i64,
            "Привет мир Vesper независимый клиент безопасность поиск",
        );
    }
    let dt_idx = t3.elapsed();
    let n_q = 1_000usize;
    let t4 = Instant::now();
    let mut hits = 0usize;
    for i in 0..n_q {
        let res = idx.query("vesper безопасность", Some((i % 50) as i64), 20);
        hits += res.len();
    }
    let dt_q = t4.elapsed();
    println!(
        "search_index: {} docs in {:.2} ms ({:.3} us/doc)",
        n_docs,
        dt_idx.as_secs_f64() * 1000.0,
        dt_idx.as_secs_f64() * 1e6 / n_docs as f64
    );
    println!(
        "search_query: {} queries in {:.2} ms ({:.3} us/query, hits={})",
        n_q,
        dt_q.as_secs_f64() * 1000.0,
        dt_q.as_secs_f64() * 1e6 / n_q as f64,
        hits
    );

    // 5. Storage FNV-1a hash (100 MiB)
    let chunk = vec![0x5Au8; 1024 * 1024];
    let t5 = Instant::now();
    let mut h_acc = 0u64;
    for _ in 0..100 {
        h_acc ^= content_hash(&chunk);
    }
    let dt_hash = t5.elapsed();
    println!(
        "storage_hash_100mib: {:.2} ms ({:.2} GiB/s, check={:016x})",
        dt_hash.as_secs_f64() * 1000.0,
        (100.0 / 1024.0) / dt_hash.as_secs_f64(),
        h_acc
    );

    // 6. Export JSON (1k messages)
    let msgs: Vec<ExportMessage<'_>> = (0..1_000)
        .map(|i| ExportMessage {
            id: i as u64,
            timestamp_unix: 1_700_000_000 + i as i64,
            sender: "Vesper",
            body: "Sample exported message body for benchmark",
        })
        .collect();
    let t6 = Instant::now();
    let json = export_messages("Bench Chat", &msgs, ExportFormat::Json);
    let dt_exp = t6.elapsed();
    println!(
        "export_json_1k_msgs: {:.2} ms ({} bytes)",
        dt_exp.as_secs_f64() * 1000.0,
        json.len()
    );

    // 7. Trigram substring search (2k docs, 500 queries)
    let mut tg = vesper_search::TrigramIndex::new(5_000);
    let t7 = Instant::now();
    for i in 0..2_000usize {
        tg.upsert(vesper_search::IndexedRecord {
            message_id: i as u64,
            chat_id: (i % 20) as i64,
            sender_id: (i % 10) as i64,
            timestamp_unix: 1_700_000_000 + i as i64,
            media_type: vesper_search::MessageMediaType::Photo,
            text: "Привет мир Vesper триграммный поиск без WebKit".to_string(),
        });
    }
    let dt_tgi = t7.elapsed();
    let t8 = Instant::now();
    let mut tg_hits = 0usize;
    for i in 0..500usize {
        tg_hits += tg
            .query(&vesper_search::TrigramQuery {
                substring: "триграмм".to_string(),
                chat_id: Some((i % 20) as i64),
                max_hits: 20,
                ..Default::default()
            })
            .len();
    }
    let dt_tgq = t8.elapsed();
    println!(
        "trigram_index_2k: {:.2} ms ({:.2} us/doc) | trigram_query_500: {:.2} ms ({:.2} us/query, hits={})",
        dt_tgi.as_secs_f64() * 1000.0,
        dt_tgi.as_secs_f64() * 1e6 / 2_000.0,
        dt_tgq.as_secs_f64() * 1000.0,
        dt_tgq.as_secs_f64() * 1e6 / 500.0,
        tg_hits
    );

    // 8. Thumbnail RGBA downscale (512x512 -> 128x128) + dhash64
    let mut img = vec![0u8; 512 * 512 * 4];
    for i in 0..(512 * 512) {
        img[i * 4] = (i & 0xFF) as u8;
        img[i * 4 + 1] = ((i >> 3) & 0xFF) as u8;
        img[i * 4 + 2] = ((i >> 6) & 0xFF) as u8;
        img[i * 4 + 3] = 255;
    }
    let t9 = Instant::now();
    let _thumb = vesper_media::generate_thumbnail_rgba(&img, 512, 512, 128, 128).unwrap();
    let dhash = vesper_media::dhash64_rgba(&img, 512, 512).unwrap();
    let dt_th = t9.elapsed();
    println!(
        "thumb_512_to_128_plus_dhash64: {:.2} ms (dhash={:016x})",
        dt_th.as_secs_f64() * 1000.0,
        dhash
    );
}

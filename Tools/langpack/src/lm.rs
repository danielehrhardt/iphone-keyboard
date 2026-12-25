use crate::count::{self, BITS};
use crate::util::*;
use crate::vocab::RESERVED;
use std::io::Write;

const MASK2: u64 = (1u64 << (2 * BITS)) - 1;

/// Modified Kneser–Ney discounts for counts 1, 2 and 3+ from the counts of counts.
fn discounts(counts: impl Iterator<Item = u64>) -> [f64; 4] {
    let mut n = [0f64; 5];
    for c in counts { if (1..=4).contains(&c) { n[c as usize] += 1.0 } }
    let y = n[1] / (n[1] + 2.0 * n[2]);
    let d = [0.0, 1.0 - 2.0 * y * n[2] / n[1], 2.0 - 3.0 * y * n[3] / n[2], 3.0 - 4.0 * y * n[4] / n[3]];
    [0.0, d[1].clamp(0.05, 0.95), d[2].clamp(0.1, 1.9), d[3].clamp(0.2, 2.9)]
}
fn d_of(d: &[f64; 4], c: u64) -> f64 { d[(c as usize).min(3)] }

struct Bigram { key: u64, adjusted: u64, raw: u64, p: f64 }

pub struct Words { pub text: Vec<String>, pub flags: Vec<String> }

pub fn load_words(lang: &str, list: &str) -> Words {
    let mut w = Words { text: RESERVED.iter().map(|s| s.to_string()).collect(), flags: vec![String::new(); 4] };
    for l in read_text(&work(lang).join(list)).lines() {
        let f: Vec<&str> = l.split('\t').collect();
        w.text.push(f[0].to_string());
        w.flags.push(f[1].to_string());
    }
    w
}

/// Letter codes as `KeyAlphabet.codes` makes them, for estimating the size of the trie.
pub fn letter_codes(word: &str) -> Vec<u8> {
    word.chars().filter_map(|c| {
        let l = c.to_lowercase().next()?;
        let folded = match l {
            'a'..='z' => l, 'ä' | 'ö' | 'ü' => l, 'ß' => 's',
            'à'..='å' | 'æ' => 'a', 'ç' => 'c', 'è'..='ë' => 'e', 'ì'..='ï' => 'i', 'ñ' => 'n', 'ò'..='õ' | 'ø' => 'o',
            'ù'..='û' => 'u', 'ý' | 'ÿ' => 'y', 'ð' => 'd', 'þ' => 't', _ => return None,
        };
        Some(match folded { 'ä' => 26, 'ö' => 27, 'ü' => 28, c => c as u8 - b'a' })
    }).collect()
}

/// Bytes `PackWriter` spends on everything but the bigrams and trigrams.
fn fixed_bytes(words: &[String], modifiers: &[String]) -> usize {
    let a = |n: usize| (n + 15) / 16 * 16;
    let v = words.len();
    let mut prefixes: Set<u64> = Set::default();
    let (mut terminals, mut letters) = (0, 0);
    let add = |codes: &[u8], prefixes: &mut Set<u64>| {
        let mut h = 1469598103934665603u64;
        for &c in codes { h = (h ^ c as u64).wrapping_mul(1099511628211); prefixes.insert(h); }
    };
    for w in &words[4..] {
        let c = letter_codes(w);
        if c.is_empty() { continue }
        letters += c.len();
        terminals += 1;
        add(&c, &mut prefixes);
        if w.contains('ß') { terminals += 1; add(&letter_codes(&w.replace('ß', "ss")), &mut prefixes) }
    }
    for m in modifiers { terminals += 1; add(&letter_codes(m), &mut prefixes) }
    let nodes = prefixes.len() + 1;
    let word_bytes: usize = words.iter().map(|w| w.len()).sum();
    let mod_bytes: usize = modifiers.iter().map(|w| w.len()).sum();
    640 + a(4 * (v + 1)) + a(word_bytes) + a(v) + 2 * a(4 * v) + a(4 * (v + 1)) + 3 * a(4 * nodes) + 2 * a(nodes) + a(4 * terminals)
        + a(4 * modifiers.len()) + a(4 * (modifiers.len() + 1)) + a(mod_bytes) + 810_000 + a(4 * (v + 1)) + a(letters) + 64
}

pub fn load_modifiers(lang: &str) -> Vec<(String, f64)> {
    std::fs::read_to_string(work(lang).join("modifiers.tsv")).unwrap_or_default().lines()
        .map(|l| { let (a, b) = l.split_once('\t').unwrap(); (a.to_string(), b.parse().unwrap()) }).collect()
}

/// Trigram counts → interpolated modified Kneser–Ney → backoff form → pruned to the size budget
/// → `out/<lang>/{vocab,bigrams,trigrams,modifiers}.tsv`.
pub fn run(lang: &str) {
    let target_mb: f64 = std::env::var("PACK_MB").ok().and_then(|v| v.parse().ok()).unwrap_or(if lang == "de" { 27.5 } else { 18.0 });
    let words = load_words(lang, "vocab.tsv");
    let v = words.text.len();
    let modifiers = load_modifiers(lang);
    let heads: Set<String> = std::fs::read_to_string(work(lang).join("heads.txt")).unwrap_or_default().lines().map(String::from).collect();
    let started = std::time::Instant::now();
    let mut starts = count::load_ngrams(lang);
    let tri = starts.split_off(starts.partition_point(|x| x.0 < 1 << BITS));
    println!("{} trigram types loaded in {:.0} s", tri.len(), started.elapsed().as_secs_f32());
    let total_tokens: f64 = starts.iter().map(|s| s.1 as f64).sum::<f64>() + tri.iter().filter(|t| t.0 >> (2 * BITS) != 0).map(|t| t.1 as f64).sum::<f64>();

    // Bigrams: raw counts after <s>, continuation counts elsewhere.
    let d3 = discounts(tri.iter().map(|t| t.1 as u64));
    let mut suffix: Vec<(u64, u32)> = tri.iter().map(|&(k, c)| (k & MASK2, c)).collect();
    suffix.sort_unstable_by_key(|x| x.0);
    let mut big: Vec<Bigram> = Vec::with_capacity(suffix.len() / 3 + starts.len());
    big.push(Bigram { key: 0, adjusted: 0, raw: 0, p: 0.0 });
    for &(w, c) in &starts { if w != 0 { big.push(Bigram { key: w, adjusted: c as u64, raw: c as u64, p: 0.0 }) } }
    let mut i = 0;
    while i < suffix.len() {
        let (key, mut j, mut raw) = (suffix[i].0, i, 0u64);
        while j < suffix.len() && suffix[j].0 == key { raw += suffix[j].1 as u64; j += 1 }
        big.push(Bigram { key, adjusted: (j - i) as u64, raw, p: 0.0 });
        i = j;
    }
    drop(suffix);
    let d2 = discounts(big.iter().skip(1).map(|b| b.adjusted));

    // Unigrams: in how many contexts a word occurs.
    let mut a1 = vec![0u64; v];
    for b in big.iter().skip(1) { a1[(b.key & ((1 << BITS) - 1)) as usize] += 1 }
    let d1 = discounts(a1.iter().copied());
    let sum1: f64 = a1.iter().sum::<u64>() as f64;
    let mut n1 = [0f64; 4];
    for &a in &a1 { if a > 0 { n1[(a as usize).min(3)] += 1.0 } }
    let gamma1 = (d1[1] * n1[1] + d1[2] * n1[2] + d1[3] * n1[3]) / sum1;
    let mut p1: Vec<f64> = a1.iter().map(|&a| ((a as f64 - d_of(&d1, a)).max(0.0) / sum1) + gamma1 / (v - 1) as f64).collect();
    p1[0] = 0.0;
    println!("discounts 1 {:.3?} 2 {:.3?} 3 {:.3?}", &d1[1..], &d2[1..], &d3[1..]);

    // Interpolated bigram probabilities and the weight each context leaves to the unigrams.
    let mut gamma2 = vec![1.0f64; v];
    let mut i = 1;
    while i < big.len() {
        let ctx = big[i].key >> BITS;
        let mut j = i;
        let (mut total, mut g) = (0f64, 0f64);
        while j < big.len() && big[j].key >> BITS == ctx { total += big[j].adjusted as f64; g += d_of(&d2, big[j].adjusted); j += 1 }
        gamma2[ctx as usize] = g / total;
        for b in &mut big[i..j] {
            b.p = (b.adjusted as f64 - d_of(&d2, b.adjusted)).max(0.0) / total + gamma2[ctx as usize] * p1[(b.key & ((1 << BITS) - 1)) as usize];
        }
        i = j;
    }
    let find = |big: &[Bigram], key: u64| big.binary_search_by_key(&key, |b| b.key).ok();

    // Interpolated trigram probabilities. Singletons are dropped here: no budget keeps them.
    struct Tri { key: u64, p: f32, score: f32 }
    let mut kept: Vec<Tri> = Vec::new();
    let mut ctx_best: Map<u64, f32> = Map::default();
    let mut i = 0;
    while i < tri.len() {
        let ctx = tri[i].0 >> BITS;
        let mut j = i;
        let (mut total, mut g) = (0f64, 0f64);
        while j < tri.len() && tri[j].0 >> BITS == ctx { total += tri[j].1 as f64; g += d_of(&d3, tri[j].1 as u64); j += 1 }
        let gamma = g / total;
        let mut best = 0f32;
        for &(key, c) in &tri[i..j] {
            if c < 2 { continue }
            let b = &big[find(&big, key & MASK2).unwrap()];
            let p = (c as f64 - d_of(&d3, c as u64)) / total + gamma * b.p;
            let score = (c as f64 / total_tokens * (p.ln() - (gamma * b.p).ln()) / 4.0) as f32;
            best = best.max(score);
            kept.push(Tri { key, p: p as f32, score });
        }
        if best > 0.0 { ctx_best.insert(ctx, best); }
        i = j;
    }
    drop(tri);

    // One threshold on (log-likelihood gain per byte) for both orders; a bigram that is the
    // context of a kept trigram stays regardless.
    let bscore: Vec<f32> = big.iter().map(|b| {
        if b.key == 0 { return f32::INFINITY }
        let (ctx, w) = ((b.key >> BITS) as usize, (b.key & ((1 << BITS) - 1)) as usize);
        let own = (b.raw as f64 / total_tokens * (b.p.ln() - (gamma2[ctx] * p1[w]).ln()) / 9.0) as f32;
        own.max(ctx_best.get(&b.key).copied().unwrap_or(0.0))
    }).collect();
    let fixed = fixed_bytes(&words.text, &modifiers.iter().map(|m| m.0.clone()).collect::<Vec<_>>());
    let budget = (target_mb * 1e6) as i64 - fixed as i64;
    let mut ts: Vec<f32> = kept.iter().map(|t| t.score).collect();
    ts.sort_unstable_by(|a, b| b.total_cmp(a));
    let mut bs = bscore.clone();
    bs.sort_unstable_by(|a, b| b.total_cmp(a));
    let bytes_at = |theta: f32| {
        let nt = ts.partition_point(|&s| s >= theta) as i64;
        let nb = bs.partition_point(|&s| s >= theta) as i64;
        4 * nt + 9 * nb
    };
    let (mut lo, mut hi) = (1e-14f32, 1e-3f32);
    for _ in 0..60 {
        let mid = (lo * hi).sqrt();
        if bytes_at(mid) > budget { lo = mid } else { hi = mid }
    }
    let theta = hi;
    kept.retain(|t| t.score >= theta);
    let keep_big: Vec<bool> = bscore.iter().map(|&s| s >= theta).collect();
    println!("fixed {:.1} MB, budget {:.1} MB for n-grams: {} bigrams, {} trigrams (theta {:.3e})", fixed as f64 / 1e6, budget as f64 / 1e6,
             keep_big.iter().filter(|&&k| k).count(), kept.len(), theta);

    // Backoff weights of the pruned model.
    let mut kept_sum_p = vec![0f64; v];
    let mut kept_sum_lower = vec![0f64; v];
    for (b, &k) in big.iter().zip(&keep_big) {
        if !k || b.key == 0 { continue }
        let (ctx, w) = ((b.key >> BITS) as usize, (b.key & ((1 << BITS) - 1)) as usize);
        kept_sum_p[ctx] += b.p;
        kept_sum_lower[ctx] += p1[w];
    }
    let alpha1: Vec<f64> = (0..v).map(|c| if kept_sum_p[c] > 0.0 { ((1.0 - kept_sum_p[c]) / (1.0 - kept_sum_lower[c])).max(1e-12) } else { 1.0 }).collect();
    let p2bo = |key: u64| -> f64 {
        match find(&big, key) {
            Some(i) if keep_big[i] => big[i].p,
            _ => alpha1[(key >> BITS) as usize] * p1[(key & ((1 << BITS) - 1)) as usize],
        }
    };
    let mut alpha2 = vec![1.0f64; big.len()];
    let mut i = 0;
    while i < kept.len() {
        let ctx = kept[i].key >> BITS;
        let (mut sp, mut sl, mut j) = (0f64, 0f64, i);
        while j < kept.len() && kept[j].key >> BITS == ctx { sp += kept[j].p as f64; sl += p2bo(kept[j].key & MASK2); j += 1 }
        let bi = find(&big, ctx).expect("trigram context without bigram");
        alpha2[bi] = ((1.0 - sp) / (1.0 - sl)).max(1e-12);
        i = j;
    }

    let out = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("out").join(lang);
    std::fs::create_dir_all(&out).unwrap();
    let ln = |p: f64| if p > 0.0 { p.ln().max(-99.0) } else { -99.0 };
    write_atomic(&out.join("vocab.tsv"), |f| {
        for id in 0..v {
            let mut flags = words.flags[id].clone();
            if heads.contains(&words.text[id]) { flags.push('H') }
            writeln!(f, "{}\t{:.4}\t{:.4}\t{}", words.text[id], ln(p1[id]), ln(alpha1[id]), flags).unwrap();
        }
    });
    write_atomic(&out.join("bigrams.tsv"), |f| {
        for (i, b) in big.iter().enumerate() {
            if !keep_big[i] { continue }
            let p = if b.key == 0 { -99.0 } else { ln(b.p) };
            writeln!(f, "{}\t{}\t{:.4}\t{:.4}", b.key >> BITS, b.key & ((1 << BITS) - 1), p, ln(alpha2[i])).unwrap();
        }
    });
    write_atomic(&out.join("trigrams.tsv"), |f| {
        for t in &kept {
            let (a, b, c) = count::unpack3(t.key);
            writeln!(f, "{a}\t{b}\t{c}\t{:.4}", ln(t.p as f64)).unwrap();
        }
    });
    write_atomic(&out.join("modifiers.tsv"), |f| for (m, p) in &modifiers { writeln!(f, "{m}\t{p:.4}").unwrap() });
    println!("lm done in {:.0} s", started.elapsed().as_secs_f32());
}

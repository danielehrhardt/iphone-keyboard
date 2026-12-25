use crate::lexicon::*;
use crate::util::*;
use crate::vocab::Vocab;
use std::io::{Read, Write};
use std::sync::Mutex;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Tok<'a> { Word(&'a str), Comma, Num, Break }

pub const SOURCES: [&str; 4] = ["subs", "tatoeba", "chat", "web"];

/// Abbreviations that end in a period, also capitalised at a sentence start ("Z.B.").
pub fn abbreviations(lang: &str) -> Set<String> {
    let mut out = Set::default();
    for w in list(&data_dir().join(format!("{lang}_abbreviations.txt"))).filter(|w| w.ends_with('.')) {
        out.insert(capitalise(&w));
        out.insert(w);
    }
    out
}

const SPACED: &[(&str, &str)] = &[
    ("z. B.", "z.B."), ("Z. B.", "Z.B."), ("d. h.", "d.h."), ("D. h.", "D.h."), ("u. a.", "u.a."), ("o. ä.", "o.ä."), ("z. T.", "z.T."),
    ("u. U.", "u.U."), ("i. d. R.", "i.d.R."), ("s. o.", "s.o."), ("s. u.", "s.u."), ("v. a.", "v.a."), ("u. v. m.", "u.v.m."),
    ("e. g.", "e.g."), ("i. e.", "i.e."), ("a. m.", "a.m."), ("p. m.", "p.m."), ("U. S.", "U.S."),
];

pub fn prepare(s: &str) -> std::borrow::Cow<'_, str> {
    if !s.contains(". ") { return s.into() }
    let mut out = std::borrow::Cow::Borrowed(s);
    for (from, to) in SPACED {
        if out.contains(from) { out = out.replace(from, to).into() }
    }
    out
}

pub fn tokenize<'a>(s: &'a str, abbr: &Set<String>, out: &mut Vec<Tok<'a>>) {
    out.clear();
    let chars: Vec<(usize, char)> = s.char_indices().collect();
    let at = |k: usize| chars.get(k).map(|c| c.1);
    let mut k = 0;
    while k < chars.len() {
        let c = chars[k].1;
        if c == ' ' || c == '\'' { k += 1; continue }
        if c == ',' { out.push(Tok::Comma); k += 1; continue }
        if !c.is_alphanumeric() {
            if out.last() != Some(&Tok::Break) && !out.is_empty() { out.push(Tok::Break) }
            k += 1;
            continue;
        }
        let start = k;
        let (mut digit, mut dotted, mut segment) = (false, false, 0);
        while k < chars.len() {
            let ch = chars[k].1;
            if ch.is_alphanumeric() {
                digit |= ch.is_numeric();
                segment += 1;
                k += 1;
                continue;
            }
            let next = at(k + 1);
            let next_alnum = next.is_some_and(|n| n.is_alphanumeric());
            let next_digit = next.is_some_and(|n| n.is_ascii_digit());
            let prev_digit = chars[k - 1].1.is_ascii_digit();
            let joins = match ch {
                '\'' | '-' => next_alnum,
                '.' => (prev_digit && next_digit) || (!digit && segment <= 2 && next.is_some_and(|n| n.is_alphabetic())),
                ',' | ':' | '/' => prev_digit && next_digit,
                _ => false,
            };
            if !joins { break }
            if ch == '.' && !prev_digit { dotted = true }
            segment = 0;
            k += 1;
        }
        let mut end = chars.get(k).map_or(s.len(), |c| c.0);
        if at(k) == Some('.') && !digit && (dotted || abbr.contains(&s[chars[start].0..end + 1])) {
            end += 1;
            k += 1;
        }
        let word = &s[chars[start].0..end];
        if digit { out.push(Tok::Num) } else { out.push(Tok::Word(word)) }
    }
    while out.last() == Some(&Tok::Break) { out.pop(); }
}

const TITLE_DE: &[&str] = &["Und", "Oder", "Der", "Die", "Das", "Den", "Dem", "Des", "Ein", "Eine", "Einen", "Einem", "Im", "In", "Mit", "Von", "Vom",
    "Zu", "Zum", "Zur", "Für", "Auf", "Ist", "Sind", "Nicht", "Ich", "Es", "Wir", "Er", "Am", "An", "Bei", "Aus", "Nach", "Wie", "Als", "Auch", "Noch", "Über"];
const TITLE_EN: &[&str] = &["The", "And", "Of", "To", "In", "For", "With", "Is", "On", "At", "Or", "From", "By", "Your", "My", "This", "That", "It", "Are", "Be"];

/// Headlines and titles capitalise words that are lowercase in running text; they say nothing
/// about casing and are left out of every count.
pub fn title_like(toks: &[Tok], german: bool) -> bool {
    let list = if german { TITLE_DE } else { TITLE_EN };
    toks.iter().enumerate().any(|(i, t)| matches!(t, Tok::Word(w) if !initial(toks, i) && list.contains(w)))
}

fn word_ok(w: &str) -> bool {
    w.chars().count() <= 40 && w.chars().all(|c| c.is_alphabetic() && (c as u32) < 0x250 || matches!(c, '\'' | '-' | '.'))
}

#[derive(Default, Clone, Copy)]
pub struct Stat { pub mid: [u32; 4], pub init: [u32; 4] }

const SHARDS: usize = 64;

fn shard_of(h: u64) -> usize { (h >> 58) as usize }

pub fn pair_key(form: &str, next: &str) -> u64 { stable_hash(&format!("{form}\u{1}{next}")) }

pub fn next_key<'a>(toks: &[Tok<'a>], i: usize) -> std::borrow::Cow<'a, str> {
    match toks.get(i + 1) {
        Some(Tok::Word(w)) => w.to_lowercase().into(),
        Some(Tok::Comma) => ",".into(),
        Some(Tok::Num) => "<num>".into(),
        _ => "</s>".into(),
    }
}

/// Positions where a capital letter says nothing about the word: the start and after a break.
pub fn initial(toks: &[Tok], i: usize) -> bool { i == 0 || toks[i - 1] == Tok::Break }

fn training_files(lang: &str) -> Vec<(usize, std::path::PathBuf)> {
    SOURCES.iter().enumerate().map(|(i, n)| (i, work(lang).join(format!("{n}.txt")))).collect()
}

/// Raise when tokenising or counting changes: it invalidates the checkpoints.
const VERSION: u32 = 2;

fn stamp_of(lang: &str, path: &std::path::Path, extra: &str) -> u64 {
    let abbr = read_text(&data_dir().join(format!("{lang}_abbreviations.txt")));
    stable_hash(&format!("{VERSION} {abbr} {} {extra}", file_stamp(path)))
}

/// Text decoded with the wrong character set ("fÃŒr", "weiû") or left with HTML entities.
fn broken(line: &str, german: bool) -> bool {
    line.contains(['Ã', 'Â', 'Œ', 'œ']) || german && line.contains('û')
        || line.contains('&') && ["uml;", "szlig;", "amp;", "quot;", "nbsp;", "apos;", "&#"].iter().any(|e| line.contains(e))
}

/// Pass 1: how often each spelling occurs, mid-sentence and at a sentence start, per source;
/// plus, for words that a dictionary knows in both casings, which word follows each casing.
pub fn stats(lang: &str) {
    let lex = Lexicon::load(lang);
    let ambiguous: Set<String> = lex.entries.iter()
        .filter(|(_, e)| (e.lower || e.weak_lower) && (e.capital || e.weak_capital)).map(|(k, _)| k.clone()).collect();
    let abbr = abbreviations(lang);
    let german = lang == "de";
    let dir = work(lang);
    let mut merged: Map<String, Stat> = Map::default();
    let mut merged_pairs: Map<u64, u32> = Map::default();
    let mut tokens = [0u64; 4];
    for (source, path) in training_files(lang) {
        let started = std::time::Instant::now();
        let done = checkpoint(&dir, &format!("stats-{}", SOURCES[source]), stamp_of(lang, &path, ""), |to| {
            count_forms(&path, &abbr, german, &ambiguous, to);
        });
        let bytes = std::fs::read(done).unwrap();
        let word = |at: usize| u32::from_le_bytes(bytes[at..at + 4].try_into().unwrap());
        let long = |at: usize| u64::from_le_bytes(bytes[at..at + 8].try_into().unwrap());
        tokens[source] = long(0);
        let (forms, pairs) = (long(8), long(16));
        let mut at = 24;
        for _ in 0..forms {
            let (mid, init, len) = (word(at), word(at + 4), bytes[at + 8] as usize);
            let form = std::str::from_utf8(&bytes[at + 9..at + 9 + len]).unwrap();
            if !merged.contains_key(form) { merged.insert(form.to_string(), Stat::default()); }
            let e = merged.get_mut(form).unwrap();
            e.mid[source] = mid;
            e.init[source] = init;
            at += 9 + len;
        }
        for _ in 0..pairs { *merged_pairs.entry(long(at)).or_default() += word(at + 8); at += 12 }
        println!("stats {}: {:.0} s, {} words", path.display(), started.elapsed().as_secs_f32(), tokens[source]);
    }
    if german { crate::spelling::correct(lang, &lex, &mut merged) }
    let mut all: Vec<(String, Stat)> = merged.into_iter().filter(|(_, s)| s.mid.iter().chain(&s.init).sum::<u32>() >= 2).collect();
    all.sort_by(|a, b| a.0.cmp(&b.0));
    write_atomic(&dir.join("forms.tsv"), |w| {
        writeln!(w, "#tokens\t{}\t{}\t{}\t{}", tokens[0], tokens[1], tokens[2], tokens[3]).unwrap();
        for (f, s) in &all {
            writeln!(w, "{f}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}", s.mid[0], s.mid[1], s.mid[2], s.mid[3], s.init[0], s.init[1], s.init[2], s.init[3]).unwrap();
        }
    });
    let mut p: Vec<(u64, u32)> = merged_pairs.into_iter().filter(|x| x.1 >= 2).collect();
    p.sort_unstable();
    write_atomic(&dir.join("pairs.bin"), |w| write_counts(w, &p));
    println!("{} forms, {} casing pairs", all.len(), p.len());
}

fn write_counts(w: &mut impl Write, counts: &[(u64, u32)]) {
    for (k, c) in counts { w.write_all(&k.to_le_bytes()).unwrap(); w.write_all(&c.to_le_bytes()).unwrap() }
}

/// token count, number of forms, number of pairs; then (mid, initial, length, form)… and (pair, count)…
fn count_forms(path: &std::path::Path, abbr: &Set<String>, german: bool, ambiguous: &Set<String>, to: &std::path::Path) {
    let forms: Vec<Mutex<Map<String, (u32, u32)>>> = (0..SHARDS).map(|_| Mutex::new(Map::default())).collect();
    let pairs: Vec<Mutex<Map<u64, u32>>> = (0..SHARDS).map(|_| Mutex::new(Map::default())).collect();
    let mut tokens = 0u64;
    par_blocks(open(path), 8 << 20, *THREADS, |block| {
        let mut local: Map<&str, (u32, u32)> = Map::default();
        let mut local_pairs: Map<u64, u32> = Map::default();
        let mut toks = vec![];
        let mut n = 0u64;
        let prepared: Vec<std::borrow::Cow<str>> = block.lines().filter(|l| !broken(l, german)).map(prepare).collect();
        for line in &prepared {
            tokenize(line, abbr, &mut toks);
            if title_like(&toks, german) { continue }
            for (i, t) in toks.iter().enumerate() {
                let Tok::Word(w) = *t else { continue };
                n += 1;
                if !word_ok(w) { continue }
                let e = local.entry(w).or_default();
                if initial(&toks, i) && !w.starts_with(|c: char| c.is_lowercase()) { e.1 += 1; continue }
                e.0 += 1;
                let low = w.to_lowercase();
                if (w == low || w == capitalise(&low)) && ambiguous.contains(&low) {
                    *local_pairs.entry(pair_key(w, &next_key(&toks, i))).or_default() += 1;
                }
            }
        }
        let mut by_shard: Vec<Vec<(&str, (u32, u32))>> = (0..SHARDS).map(|_| vec![]).collect();
        for (w, s) in local { by_shard[shard_of(stable_hash(w))].push((w, s)) }
        for (i, v) in by_shard.into_iter().enumerate() {
            let mut m = forms[i].lock().unwrap();
            for (w, s) in v {
                if let Some(e) = m.get_mut(w) { e.0 += s.0; e.1 += s.1 } else { m.insert(w.to_string(), s); }
            }
        }
        let mut by_shard: Vec<Vec<(u64, u32)>> = (0..SHARDS).map(|_| vec![]).collect();
        for (k, c) in local_pairs { by_shard[shard_of(k)].push((k, c)) }
        for (i, v) in by_shard.into_iter().enumerate() {
            let mut m = pairs[i].lock().unwrap();
            for (k, c) in v { *m.entry(k).or_default() += c }
        }
        n
    }, |n| tokens += n);
    let mut forms: Vec<(String, (u32, u32))> = forms.into_iter().flat_map(|m| m.into_inner().unwrap()).collect();
    forms.sort_unstable();
    let mut pairs: Vec<(u64, u32)> = pairs.into_iter().flat_map(|m| m.into_inner().unwrap()).collect();
    pairs.sort_unstable();
    write_atomic(to, |w| {
        for n in [tokens, forms.len() as u64, pairs.len() as u64] { w.write_all(&n.to_le_bytes()).unwrap() }
        for (f, (mid, init)) in &forms {
            w.write_all(&mid.to_le_bytes()).unwrap();
            w.write_all(&init.to_le_bytes()).unwrap();
            w.write_all(&[f.len() as u8]).unwrap();
            w.write_all(f.as_bytes()).unwrap();
        }
        write_counts(w, &pairs);
    });
}

pub struct Forms { pub tokens: [u64; 4], pub stats: Vec<(String, Stat)> }

pub fn load_forms(lang: &str) -> Forms {
    let text = read_text(&work(lang).join("forms.tsv"));
    let mut lines = text.lines();
    let head: Vec<u64> = lines.next().unwrap().split('\t').skip(1).map(|x| x.parse().unwrap()).collect();
    let stats = lines.map(|l| {
        let f: Vec<&str> = l.split('\t').collect();
        let n: Vec<u32> = f[1..9].iter().map(|x| x.parse().unwrap()).collect();
        (f[0].to_string(), Stat { mid: [n[0], n[1], n[2], n[3]], init: [n[4], n[5], n[6], n[7]] })
    }).collect();
    Forms { tokens: [head[0], head[1], head[2], head[3]], stats }
}

pub fn load_pairs(lang: &str) -> Map<u64, u32> {
    let bytes = std::fs::read(work(lang).join("pairs.bin")).unwrap();
    bytes.chunks_exact(12).map(|c| (u64::from_le_bytes(c[..8].try_into().unwrap()), u32::from_le_bytes(c[8..].try_into().unwrap()))).collect()
}

pub const BITS: u32 = 21;
pub fn pack3(a: u32, b: u32, c: u32) -> u64 { (a as u64) << (2 * BITS) | (b as u64) << BITS | c as u64 }
pub fn unpack3(k: u64) -> (u32, u32, u32) {
    let m = (1u64 << BITS) - 1;
    ((k >> (2 * BITS)) as u32, ((k >> BITS) & m) as u32, (k & m) as u32)
}

/// Share of each source that goes into the n-gram counts. Subsampling instead of weighting keeps
/// counts whole, which Kneser–Ney's count-of-count statistics need.
pub fn keep_rates(lang: &str) -> [f64; 4] {
    let get = |k: &str, d: f64| std::env::var(k).ok().and_then(|v| v.parse().ok()).unwrap_or(d);
    // About 100 million web tokens next to 535 (de) / 580 (en) million of subtitles.
    [1.0, 1.0, get("CHAT_KEEP", 1.0), get("WEB_KEEP", if lang == "de" { 0.06 } else { 0.12 })]
}

/// Pass 2: trigram counts over truecased word ids. Every segment starts with `<s>`; the
/// bigrams (`<s>`, w) are kept as (0, 0, w) because nothing precedes them.
pub fn ngrams(lang: &str) {
    let vocab = Vocab::load(lang);
    let abbr = abbreviations(lang);
    let mut words = stable_hash(&read_text(&work(lang).join("vocab.tsv"))).to_string();
    if lang == "de" { words += &format!(" {}", stable_hash(&read_text(&work(lang).join("spelling.tsv")))) }
    for (source, path) in training_files(lang) {
        let rate = (keep_rates(lang)[source] * 1000.0) as u64;
        checkpoint(&work(lang), &format!("ngrams-{}", SOURCES[source]), stamp_of(lang, &path, &format!("{words} {rate}")), |to| {
            count_ngrams(&path, &vocab, &abbr, lang == "de", rate, to);
        });
    }
}

fn count_ngrams(path: &std::path::Path, vocab: &Vocab, abbr: &Set<String>, german: bool, rate: u64, to: &std::path::Path) {
    let started = std::time::Instant::now();
    let shards: Vec<Mutex<Map<u64, u32>>> = (0..SHARDS).map(|_| Mutex::new(Map::default())).collect();
    let (mut total, mut unknown) = (0u64, 0u64);
    par_blocks(open(path), 8 << 20, *THREADS, |block| {
        let mut keys: Vec<u64> = Vec::with_capacity(block.len() / 4);
        let mut ids = vec![];
        let (mut n, mut unk) = (0u64, 0u64);
        for line in block.lines() {
            if broken(line, german) || rate < 1000 && stable_hash(line) % 1000 >= rate { continue }
            let line = prepare(line);
            let mut toks = Vec::with_capacity(48);
            tokenize(&line, abbr, &mut toks);
            if title_like(&toks, german) { continue }
            vocab.map_sentence(&toks, &mut ids);
            for seg in ids.split(|&x| x == u32::MAX) {
                if seg.is_empty() { continue }
                n += seg.len() as u64;
                unk += seg.iter().filter(|&&x| x == 1).count() as u64;
                keys.push(pack3(0, 0, seg[0]));
                if seg.len() >= 2 { keys.push(pack3(0, seg[0], seg[1])) }
                for t in seg.windows(3) { keys.push(pack3(t[0], t[1], t[2])) }
            }
        }
        keys.sort_unstable();
        let mut by_shard: Vec<Vec<(u64, u32)>> = (0..SHARDS).map(|_| vec![]).collect();
        for run in keys.chunk_by(|a, b| a == b) {
            by_shard[shard_of(run[0].wrapping_mul(0x9E37_79B9_7F4A_7C15))].push((run[0], run.len() as u32));
        }
        for (s, v) in by_shard.into_iter().enumerate() {
            let mut m = shards[s].lock().unwrap();
            for (k, c) in v { *m.entry(k).or_default() += c }
        }
        (n, unk)
    }, |(n, unk)| { total += n; unknown += unk });
    let mut tri: Vec<(u64, u32)> = Vec::with_capacity(shards.iter().map(|s| s.lock().unwrap().len()).sum());
    for s in shards { tri.extend(s.into_inner().unwrap()) }
    tri.sort_unstable();
    write_atomic(to, |w| write_counts(w, &tri));
    println!("ngrams {}: {:.0} s, {total} tokens, unknown {:.2}%, {} trigram types", path.display(), started.elapsed().as_secs_f32(),
             100.0 * unknown as f64 / total as f64, tri.len());
}

/// The checkpoints of all sources merged, sorted by key; (0, 0, w) are the sentence starts.
pub fn load_ngrams(lang: &str) -> Vec<(u64, u32)> {
    let mut readers: Vec<_> = SOURCES.iter().map(|n| {
        let prefix = format!("ngrams-{n}.");
        let path = std::fs::read_dir(work(lang)).unwrap().flatten().map(|e| e.path())
            .find(|p| { let f = p.file_name().unwrap().to_string_lossy().to_string(); f.starts_with(&prefix) && f.ends_with(".bin") })
            .unwrap_or_else(|| panic!("no n-gram counts for {n}; run `langpack ngrams {lang}`"));
        std::io::BufReader::with_capacity(1 << 22, std::fs::File::open(path).unwrap())
    }).collect();
    let next = |r: &mut std::io::BufReader<std::fs::File>| {
        let mut b = [0u8; 12];
        r.read_exact(&mut b).ok().map(|_| (u64::from_le_bytes(b[..8].try_into().unwrap()), u32::from_le_bytes(b[8..].try_into().unwrap())))
    };
    let mut heads: Vec<Option<(u64, u32)>> = readers.iter_mut().map(next).collect();
    let mut out = vec![];
    while let Some(key) = heads.iter().flatten().map(|h| h.0).min() {
        let mut count = 0;
        for (h, r) in heads.iter_mut().zip(&mut readers) {
            if let Some((k, c)) = *h { if k == key { count += c; *h = next(r) } }
        }
        out.push((key, count));
    }
    out
}

pub fn show_tokens(lang: &str) {
    let abbr = abbreviations(lang);
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).unwrap();
    for l in input.lines() {
        let l = prepare(l);
        let mut toks = vec![];
        tokenize(&l, &abbr, &mut toks);
        println!("{}", toks.iter().map(|t| match t { Tok::Word(w) => w.to_string(), Tok::Comma => ",".into(), Tok::Num => "<num>".into(), Tok::Break => "|".into() }).collect::<Vec<_>>().join(" "));
    }
}

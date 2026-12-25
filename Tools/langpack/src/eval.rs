use crate::count::{self, Tok};
use crate::lexicon::capitalise;
use crate::util::*;
use crate::vocab::Vocab;
use std::io::Write;

fn q(lp: f32) -> f32 { -((-lp / 0.1).round().clamp(0.0, 254.0)) * 0.1 }

/// The tables in `out/<lang>` read back the way `LanguagePack` lays them out and scores them.
pub struct Model {
    pub uni: Vec<f32>,
    pub uni_bo: Vec<f32>,
    pub flags: Vec<String>,
    big_start: Vec<u32>,
    big: Vec<(u32, f32, f32)>,
    tri_start: Vec<u32>,
    tri: Vec<(u32, f32)>,
    top: Vec<u32>,
}

impl Model {
    pub fn load(dir: &std::path::Path) -> Model {
        let (mut uni, mut uni_bo, mut flags) = (vec![], vec![], vec![]);
        for l in read_text(&dir.join("vocab.tsv")).lines() {
            let f: Vec<&str> = l.split('\t').collect();
            uni.push(f[1].parse::<f32>().unwrap());
            uni_bo.push(f32::min(0.0, f[2].parse::<f32>().unwrap()));
            flags.push(f.get(3).unwrap_or(&"").to_string());
        }
        let v = uni.len();
        let mut big_start = vec![0u32; v + 1];
        let mut big = vec![];
        let mut keys = vec![];
        for l in read_text(&dir.join("bigrams.tsv")).lines() {
            let f: Vec<&str> = l.split('\t').collect();
            let (a, b): (u32, u32) = (f[0].parse().unwrap(), f[1].parse().unwrap());
            big_start[a as usize + 1] += 1;
            big.push((b, q(f[2].parse().unwrap()), q(f[3].parse().unwrap())));
            keys.push((a as u64) << 32 | b as u64);
        }
        for i in 0..v { big_start[i + 1] += big_start[i] }
        let mut tri_start = vec![0u32; big.len() + 1];
        let mut tri = vec![];
        let mut bi = 0usize;
        for l in read_text(&dir.join("trigrams.tsv")).lines() {
            let f: Vec<&str> = l.split('\t').collect();
            let (a, b, c): (u64, u64, u32) = (f[0].parse().unwrap(), f[1].parse().unwrap(), f[2].parse().unwrap());
            while keys[bi] < (a << 32 | b) { bi += 1 }
            assert_eq!(keys[bi], a << 32 | b, "trigram without bigram");
            tri_start[bi + 1] += 1;
            tri.push((c, q(f[3].parse().unwrap())));
        }
        for i in 0..big.len() { tri_start[i + 1] += tri_start[i] }
        let mut top: Vec<u32> = (4..v as u32).collect();
        top.sort_by(|&a, &b| uni[b as usize].total_cmp(&uni[a as usize]));
        top.truncate(300);
        Model { uni, uni_bo, flags, big_start, big, tri_start, tri, top }
    }

    fn find_big(&self, a: u32, b: u32) -> Option<usize> {
        let r = self.big_start[a as usize] as usize..self.big_start[a as usize + 1] as usize;
        self.big[r.clone()].binary_search_by_key(&b, |x| x.0).ok().map(|i| r.start + i)
    }

    /// (trigram range, bigram range, trigram backoff, bigram backoff) for a context.
    fn context(&self, before: u32, prev: u32) -> (std::ops::Range<usize>, std::ops::Range<usize>, f32, f32) {
        let br = self.big_start[prev as usize] as usize..self.big_start[prev as usize + 1] as usize;
        match self.find_big(before, prev) {
            Some(i) => (self.tri_start[i] as usize..self.tri_start[i + 1] as usize, br, self.big[i].2, self.uni_bo[prev as usize]),
            None => (0..0, br, 0.0, self.uni_bo[prev as usize]),
        }
    }

    pub fn log_prob(&self, before: u32, prev: u32, w: u32) -> f32 {
        let (tr, br, bo3, bo2) = self.context(before, prev);
        if let Ok(i) = self.tri[tr.clone()].binary_search_by_key(&w, |x| x.0) { return self.tri[tr.start + i].1 }
        if let Ok(i) = self.big[br.clone()].binary_search_by_key(&w, |x| x.0) { return bo3 + self.big[br.start + i].1 }
        bo3 + bo2 + self.uni[w as usize]
    }

    pub fn predict(&self, before: u32, prev: u32, k: usize) -> Vec<(u32, f32)> {
        let (tr, br, bo3, bo2) = self.context(before, prev);
        let (tr, br) = (&self.tri[tr], &self.big[br]);
        let mut best: Vec<(u32, f32)> = Vec::with_capacity(k + 1);
        let mut offer = |w: u32, p: f32, seen: &dyn Fn() -> bool| {
            if w < 4 || best.len() == k && best[k - 1].1 >= p || self.flags[w as usize].contains('X') || seen() { return }
            let at = best.partition_point(|b| b.1 >= p);
            best.insert(at, (w, p));
            best.truncate(k);
        };
        let in_tri = |w: u32| tr.binary_search_by_key(&w, |x| x.0).is_ok();
        let in_big = |w: u32| br.binary_search_by_key(&w, |x| x.0).is_ok();
        for &(w, p) in tr { offer(w, p, &|| false) }
        for &(w, p, _) in br { offer(w, bo3 + p, &|| in_tri(w)) }
        for &w in &self.top { offer(w, bo3 + bo2 + self.uni[w as usize], &|| in_tri(w) || in_big(w)) }
        best
    }
}

#[derive(Default)]
struct Score { logp: f64, n: u64, unk: u64, logp_known: f64, words: u64, top1: u64, top3: u64, covered: u64, lower_words: u64, lower_covered: u64 }

fn score_file(model: &Model, vocab: &Vocab, abbr: &Set<String>, path: &std::path::Path, limit: usize, predict: bool, oov: &mut Map<String, u32>) -> Score {
    let mut s = Score::default();
    let text = read_text(path);
    let lines: Vec<&str> = text.lines().take(limit).collect();
    let results: Vec<(Score, Vec<String>)> = std::thread::scope(|sc| {
        let chunks: Vec<&[&str]> = lines.chunks(lines.len().div_ceil(*THREADS).max(1)).collect();
        let handles: Vec<_> = chunks.into_iter().map(|chunk| sc.spawn(move || {
            let mut s = Score::default();
            let mut missing = vec![];
            let mut ids = vec![];
            for line in chunk {
                let line = count::prepare(line);
                let mut toks = Vec::with_capacity(48);
                count::tokenize(&line, abbr, &mut toks);
                let (mut before, mut prev) = (0u32, 0u32);
                for i in 0..toks.len() {
                    ids.clear();
                    vocab.map_token(&toks, i, &mut ids);
                    if ids[0] == u32::MAX { before = 0; prev = 0; continue }
                    let first = ids[0];
                    let known = !ids.contains(&1);
                    if let Tok::Word(w) = toks[i] {
                        s.words += 1;
                        let initial = count::initial(&toks, i);
                        let lower = w.chars().next().is_some_and(|c| c.is_lowercase());
                        if known { s.covered += 1 } else { missing.push(if initial && !lower { w.to_lowercase() } else { w.to_string() }) }
                        if lower || initial && vocab.by_lower.get(&w.to_lowercase()).is_some_and(|c| c.iter().any(|x| vocab.words[x.0 as usize].starts_with(|c: char| c.is_lowercase()))) || initial && !known && w != capitalise(&w.to_lowercase()) {
                            s.lower_words += 1;
                            if known { s.lower_covered += 1 }
                        }
                        if first >= 4 && ids.len() == 1 && predict {
                            let p = model.predict(before, prev, 3);
                            if p.first().is_some_and(|x| x.0 == first) { s.top1 += 1 }
                            if p.iter().any(|x| x.0 == first) { s.top3 += 1 }
                        }
                    }
                    for &id in ids.iter() {
                        let lp = model.log_prob(before, prev, id) as f64;
                        s.logp += lp;
                        s.n += 1;
                        if id == 1 { s.unk += 1 } else { s.logp_known += lp }
                        before = prev;
                        prev = id;
                    }
                }
            }
            (s, missing)
        })).collect();
        handles.into_iter().map(|h| h.join().unwrap()).collect()
    });
    for (r, missing) in results {
        s.logp += r.logp; s.n += r.n; s.unk += r.unk; s.logp_known += r.logp_known; s.words += r.words; s.top1 += r.top1;
        s.top3 += r.top3; s.covered += r.covered; s.lower_words += r.lower_words; s.lower_covered += r.lower_covered;
        for m in missing { *oov.entry(m).or_default() += 1 }
    }
    s
}

pub fn run(lang: &str) {
    let out = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("out").join(lang);
    let model = Model::load(&out);
    let vocab = Vocab::load(lang);
    let abbr = count::abbreviations(lang);
    let mut report = String::new();
    let mut oov: Map<String, u32> = Map::default();
    let bench = corpora().join("bench");
    let sets = [("sentences", bench.join(format!("{lang}_sentences.txt")), 4000), ("subs", work(lang).join("heldout.subs.txt"), 20000),
                ("chat", work(lang).join("heldout.chat.txt"), 20000), ("web", work(lang).join("heldout.web.txt"), 10000)];
    report += "set        ppl   ppl(known)  oov%   top1%  top3%  cover%  lower-cover%\n";
    for (name, path, limit) in &sets {
        let s = score_file(&model, &vocab, &abbr, path, *limit, true, &mut oov);
        let known = s.n - s.unk;
        let line = format!("{name:9} {:6.1} {:8.1} {:8.2} {:6.1} {:6.1} {:7.2} {:8.2}\n",
            (-s.logp / s.n as f64).exp(), (-s.logp_known / known as f64).exp(), 100.0 * s.unk as f64 / s.n as f64,
            100.0 * s.top1 as f64 / s.words as f64, 100.0 * s.top3 as f64 / s.words as f64,
            100.0 * s.covered as f64 / s.words as f64, 100.0 * s.lower_covered as f64 / s.lower_words.max(1) as f64);
        report += &line;
    }
    // Coverage on the whole held-out text, for the list of gaps.
    let mut all_oov: Map<String, u32> = Map::default();
    score_file(&model, &vocab, &abbr, &bench.join(format!("{lang}_heldout.txt")), 200_000, false, &mut all_oov);
    let mut gaps: Vec<(String, u32)> = all_oov.into_iter().collect();
    gaps.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    write_atomic(&out.join("oov.txt"), |f| for (w, n) in gaps.iter().take(300) { writeln!(f, "{w}\t{n}").unwrap() });
    let lower_gaps: Vec<&(String, u32)> = gaps.iter().filter(|g| g.0.starts_with(|c: char| c.is_lowercase())).take(300).collect();
    write_atomic(&out.join("oov_lower.txt"), |f| for (w, n) in &lower_gaps { writeln!(f, "{w}\t{n}").unwrap() });

    let probes: &[&str] = if lang == "de" {
        &["ich habe", "vielen", "wie geht es", "guten", "bis", "ich freue mich", "ich glaube ,", ", dass", "hast du", "kannst du", "wir sehen uns", "alles gute zum", "frohe", "ich bin", "danke für", "ich liebe", "<s>"]
    } else {
        &["i have", "thank", "how are", "good", "see you", "i'm looking forward to", "i think", "do you", "can you", "happy", "i love", "what are you", "<s>"]
    };
    report += "\n";
    for p in probes {
        let mut ids = vec![0u32, 0u32];
        for w in p.split(' ').filter(|w| *w != "<s>") {
            ids.push(if w == "," { 3 } else { vocab.exact.get(w).or_else(|| vocab.by_lower.get(w).map(|c| &c[0].0)).copied().unwrap_or(1) });
        }
        let n = ids.len();
        let pred = model.predict(ids[n - 2], ids[n - 1], 8);
        report += &format!("{p:>22} → {}\n", pred.iter().map(|(w, lp)| format!("{} ({:.1})", vocab.words[*w as usize], lp)).collect::<Vec<_>>().join(", "));
    }
    report += &format!("\nmost frequent held-out OOV: {}\n", gaps.iter().take(60).map(|g| g.0.as_str()).collect::<Vec<_>>().join(" "));
    report += &format!("lowercase OOV: {}\n", lower_gaps.iter().take(60).map(|g| g.0.as_str()).collect::<Vec<_>>().join(" "));
    print!("{report}");
    std::fs::write(out.join("eval.txt"), report).unwrap();
}

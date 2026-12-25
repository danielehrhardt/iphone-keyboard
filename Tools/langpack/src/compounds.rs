use crate::count;
use crate::lexicon::*;
use crate::lm::load_words;
use crate::util::*;
use std::io::Write;

fn words_of(name: &str) -> Set<String> {
    list(&data_dir().join(name)).flat_map(|l| l.split(' ').map(String::from).collect::<Vec<_>>()).collect()
}

/// A head without its inflection, to count heads and not their forms: Märkte, Märkten, Markt.
fn stem(head: &str) -> String {
    let flat: String = head.chars().map(|c| match c { 'ä' => 'a', 'ö' => 'o', 'ü' => 'u', c => c }).collect();
    for s in ["ern", "en", "er", "es", "e", "n", "s"] {
        if let Some(x) = flat.strip_suffix(s) { if x.chars().count() >= 3 { return x.to_string() } }
    }
    flat
}

/// Splits the long nouns of the corpus into a known first part with its linking letters and a
/// known noun; first parts that combine with several heads become modifiers, nouns that end
/// compounds of several modifiers get the flag H.
pub fn run(lang: &str) {
    let lex = Lexicon::load(lang);
    let english = Lexicon::load("en");
    let words = load_words(lang, "vocab.full.tsv");
    let forms = count::load_forms(lang);
    let (no_modifier, no_head) = (words_of("de_no_modifier.txt"), words_of("de_no_head.txt"));
    // Names make nonsense parts: Inge|burg, Jan|sohn, Baus|tian.
    let mut names: Set<String> = ["de_names.txt", "en_names.txt"].iter().flat_map(|f| words_of(f)).map(|n| n.to_lowercase()).collect();
    names.extend(crate::vocab::place_names(lang).into_iter().map(|p| p.to_lowercase()));
    let proper = |w: &str| names.contains(w) || english.get(w).capital && !english.get(w).lower;
    let capital: Set<String> = words.text.iter().filter(|w| *w == &capitalise(&w.to_lowercase()) && capitalised(w)).map(|w| w.to_lowercase()).collect();
    let mut freq: Map<String, f64> = Map::default();
    for (f, s) in &forms.stats {
        if capitalised(f) && f.chars().skip(1).all(|c| c.is_lowercase()) {
            *freq.entry(f.to_lowercase()).or_default() += s.mid.iter().sum::<u32>() as f64;
        }
    }
    let count_of = |w: &str| freq.get(w).copied().unwrap_or(0.0);
    let noun = |w: &str| capital.contains(w) && !proper(w) && (lex.get(w).capital || count_of(w) >= 2000.0);
    // Names carry "s" and "en" too: only what the dictionary also inflects as a noun or knows as one word.
    let adjective = |w: &str| lex.get(w).lower && ["e", "er", "es", "en"].iter().all(|s| lex.get(&format!("{w}{s}")).lower);
    let verb = |w: &str| w.chars().count() >= 3 && lex.get(&format!("{w}en")).lower && lex.get(&format!("{w}t")).lower;
    let base = |m: &str| -> Option<f64> {
        if m.chars().count() < 3 || no_modifier.contains(m) { return None }
        if english.strong(m) && !lex.strong(m) && !lex.compound_begin.contains(m) { return None }
        let mut best: Option<f64> = None;
        let mut offer = |n: f64| if n >= 200.0 { best = Some(best.unwrap_or(0.0).max(n)) };
        if noun(m) { offer(count_of(m)) }
        for link in ["s", "es", "n", "en", "er", "e", "ens"] {
            if let Some(b) = m.strip_suffix(link) { if b.chars().count() >= 3 && !no_modifier.contains(b) && noun(b) { offer(count_of(b)) } }
        }
        let longer = format!("{m}e");
        if m.chars().count() >= 4 && noun(&longer) { offer(count_of(&longer)) }
        if adjective(m) || verb(m) || lex.compound_begin.contains(m) && m.chars().count() >= 4 { offer(1000.0) }
        best
    };
    let head = |h: &str| -> Option<f64> {
        let n = h.chars().count();
        if n < 3 || no_head.contains(h) || !noun(h) || !lex.get(h).capital { return None }
        let c = count_of(h);
        (c >= if n == 3 { 20_000.0 } else { 300.0 }).then_some(c)
    };

    let mut modifiers: Map<String, (f64, Set<String>)> = Map::default();
    let mut heads: Map<String, Set<String>> = Map::default();
    let mut splits: Vec<(String, String, String)> = vec![];
    let mut split = 0;
    for (w, &n) in &freq {
        let len = w.chars().count();
        if len < 7 || n < 3.0 || !(lex.get(w).capital || n >= 10.0 && !proper(w)) || w.contains(['-', '\'', '.']) { continue }
        let mut found: Vec<(f64, &str, &str)> = vec![];
        for (i, _) in w.char_indices().skip(3) {
            let (m, h) = w.split_at(i);
            let (Some(a), Some(b)) = (base(m), head(h)) else { continue };
            let short = |s: &str| if s.chars().count() == 3 { 3.0 } else { 0.0 };
            found.push((a.ln() + b.ln() - short(m) - short(h), m, h));
        }
        let Some(best) = found.iter().map(|f| f.0).max_by(|a, b| a.total_cmp(b)) else { continue };
        split += 1;
        for (score, m, h) in found {
            if score < best - 0.5 { continue }
            let e = modifiers.entry(m.to_string()).or_default();
            e.0 += n.min(20_000.0);
            e.1.insert(stem(h));
            heads.entry(h.to_string()).or_default().insert(m.to_string());
            splits.push((w.clone(), m.to_string(), capitalise(h)));
        }
    }
    // A first part the dictionary backs needs fewer heads than one only the corpus suggests.
    let backed = |m: &str| lex.compound_begin.contains(m) || ["s", "es", "n", "en", "er", "e", "ens", ""].iter()
        .any(|l| m.strip_suffix(l).is_some_and(|b| b.chars().count() >= 3 && (lex.get(b).capital || lex.get(b).lower)));
    let mut kept: Vec<(String, f64, usize)> = modifiers.into_iter()
        .filter(|(m, (_, h))| h.len() >= if m.chars().count() == 3 { 15 } else if backed(m) { 8 } else { 15 })
        .map(|(m, (n, h))| (m, n.sqrt() * h.len() as f64, h.len())).collect();
    let total: f64 = kept.iter().map(|k| k.1).sum();
    kept.sort_by(|a, b| b.1.total_cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
    let names: Set<&String> = kept.iter().map(|k| &k.0).collect();
    let mut ends: Vec<String> = heads.into_iter().filter(|(_, m)| m.iter().filter(|m| names.contains(m)).count() >= 5).map(|(h, _)| capitalise(&h)).collect();
    ends.sort();
    let dir = work(lang);
    let ending: Set<&String> = ends.iter().collect();
    let mut built: Vec<String> = splits.iter().filter(|(_, m, h)| names.contains(m) && ending.contains(h) && count_of(&h.to_lowercase()) >= 2000.0)
        .map(|s| capitalise(&s.0)).collect();
    built.sort();
    built.dedup();
    write_atomic(&dir.join("compounds.txt"), |f| for c in &built { writeln!(f, "{c}").unwrap() });
    write_atomic(&dir.join("modifiers.tsv"), |f| for (m, p, _) in &kept { writeln!(f, "{m}\t{:.4}", (p / total).ln()).unwrap() });
    write_atomic(&dir.join("heads.txt"), |f| for h in &ends { writeln!(f, "{h}").unwrap() });
    println!("{split} compounds split, {} modifiers, {} heads", kept.len(), ends.len());
}

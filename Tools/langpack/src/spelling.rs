use crate::count::Stat;
use crate::lexicon::*;
use crate::util::*;
use std::io::Write;

/// "Masstab" and "Fussohle" also lost the s that follows.
const WRITTEN: [(&str, &str); 5] = [("ss", "ß"), ("ss", "ßs"), ("ae", "ä"), ("oe", "ö"), ("ue", "ü")];

fn variants(w: &str, from: usize, changed: bool, out: &mut Vec<String>) {
    if changed { out.push(w.to_string()) }
    for i in (from..w.len()).filter(|&i| w.is_char_boundary(i)) {
        for (two, one) in WRITTEN {
            if w[i..].starts_with(two) { variants(&format!("{}{one}{}", &w[..i], &w[i + 2..]), i + one.len(), true, out) }
        }
    }
}

struct Speller<'a> { lex: &'a Lexicon, english: Lexicon, keep: Set<String>, freq: Map<String, f64>, sharp: Vec<&'a String> }

impl Speller<'_> {
    fn count(&self, w: &str) -> f64 { self.freq.get(w).copied().unwrap_or(0.0) }

    /// The standard spelling of a word written the Swiss way or without umlauts, if it is one.
    fn word(&self, w: &str) -> Option<String> {
        let mut found = vec![];
        if w.chars().count() < 4 || !WRITTEN.iter().any(|x| w.contains(x.0)) || self.keep.contains(w) { return None }
        variants(w, 0, false, &mut found);
        let (lex, n) = (self.lex, self.count(w));
        let ambiguous = lex.strong(w) || lex.compound(w) || self.english.strong(w);
        found.into_iter().filter(|v| {
            let (known, m) = (lex.strong(v) || lex.compound(v), self.count(v));
            // Masse and Maße are both words; "Geldbusse" and "grösstmöglich" only pass for one by chance.
            // Hoechst and Goering are names, whatever "höchst" counts.
            let umlauts = ["ae", "oe", "ue"].iter().any(|d| w.matches(d).count() > v.matches(d).count());
            if ambiguous { return known && !umlauts && m >= if lex.strong(w) { 10.0 } else { 3.0 } * n && m >= 10.0 }
            if v.len() > w.len() && m < 3.0 * n { return false }
            let common = m >= 5.0 * n && m >= 50.0;
            known || common && (self.sharp.iter().any(|s| v.contains(s.as_str())) || lex.joined(v) || lex.get(&format!("{v}e")).lower)
        }).max_by(|a, b| self.count(a).total_cmp(&self.count(b)).then_with(|| b.cmp(a)))
    }

    fn whole(&self, w: &str) -> Option<String> {
        if self.keep.contains(w) { return None }
        if !w.contains(['-', '\'']) { return self.word(w) }
        let new: String = w.split_inclusive(['-', '\'']).map(|p| {
            let part = p.trim_end_matches(['-', '\'']);
            self.word(part).map_or(p.to_string(), |v| v + &p[part.len()..])
        }).collect();
        (new != w && self.count(&new) >= self.count(w)).then_some(new)
    }
}

/// `to` in the casing of `form`, part by part: "US-Aussenminister" stays "US-".
pub fn recase(form: &str, to: &str) -> String {
    form.split_inclusive(['-', '\'']).zip(to.split_inclusive(['-', '\''])).map(|(f, t)| {
        if f.to_lowercase() == t { f.to_string() } else if capitalised(f) { capitalise(t) } else { t.to_string() }
    }).collect()
}

/// Hands the counts of "Fussball", "Massstab" and "Kuehlschrank" to the right spelling and writes
/// down who got them, so that the n-grams follow.
pub fn correct(lang: &str, lex: &Lexicon, forms: &mut Map<String, Stat>) {
    let mut keep: Set<String> = ["keep", "allow", "names"].iter().flat_map(|n| list(&data_dir().join(format!("de_{n}.txt")))).map(|w| w.to_lowercase()).collect();
    keep.extend(crate::vocab::place_names(lang).into_iter().map(|p| p.to_lowercase()));
    let mut freq: Map<String, f64> = Map::default();
    for (f, s) in forms.iter() { *freq.entry(f.to_lowercase()).or_default() += s.mid.iter().chain(&s.init).sum::<u32>() as f64 }
    let sharp = lex.compound_begin.iter().filter(|b| b.contains('ß')).collect();
    let speller = Speller { lex, english: Lexicon::load("en"), keep, freq, sharp };
    let mut map: Vec<(&String, String)> = speller.freq.iter().filter(|x| *x.1 >= 2.0).filter_map(|(w, _)| Some((w, speller.whole(w)?))).collect();
    map.sort_by(|a, b| speller.count(b.0).total_cmp(&speller.count(a.0)).then_with(|| a.0.cmp(b.0)));
    write_atomic(&work(lang).join("spelling.tsv"), |f| for (from, to) in &map {
        writeln!(f, "{from}\t{to}\t{}\t{}", speller.count(from), speller.count(to)).unwrap()
    });
    let map: Map<&String, String> = map.into_iter().collect();
    let moved: Vec<(String, String)> = forms.keys().filter_map(|f| Some((f.clone(), recase(f, map.get(&f.to_lowercase())?)))).collect();
    println!("{} spellings corrected", map.len());
    for (from, to) in moved {
        let s = forms.remove(&from).unwrap();
        let e = forms.entry(to).or_default();
        for k in 0..4 { e.mid[k] += s.mid[k]; e.init[k] += s.init[k] }
    }
}

pub fn load(lang: &str) -> Map<String, String> {
    if lang != "de" { return Map::default() }
    read_text(&work(lang).join("spelling.tsv")).lines().map(|l| { let mut f = l.split('\t'); (f.next().unwrap().into(), f.next().unwrap().into()) }).collect()
}

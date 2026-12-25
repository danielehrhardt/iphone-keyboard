use crate::count::{self, Stat, Tok};
use crate::lexicon::*;
use crate::util::*;
use std::io::Write;

pub const RESERVED: [&str; 4] = ["<s>", "<unk>", "<num>", ","];

pub struct Vocab {
    pub words: Vec<String>,
    pub flags: Vec<String>,
    pub exact: Map<String, u32>,
    /// Included casings of a spelling, most common mid-sentence casing first, with its share.
    pub by_lower: Map<String, Vec<(u32, f32)>>,
    pairs: Map<u64, u32>,
    spelling: Map<String, String>,
}

impl Vocab {
    pub fn load(lang: &str) -> Vocab {
        let mut v = Vocab { words: RESERVED.iter().map(|s| s.to_string()).collect(), flags: vec![String::new(); 4],
                            exact: Map::default(), by_lower: Map::default(), pairs: count::load_pairs(lang),
                            spelling: crate::spelling::load(lang) };
        for line in read_text(&work(lang).join("vocab.tsv")).lines() {
            let f: Vec<&str> = line.split('\t').collect();
            let id = v.words.len() as u32;
            v.exact.insert(f[0].to_string(), id);
            v.by_lower.entry(f[0].to_lowercase()).or_default().push((id, f[3].parse().unwrap()));
            v.words.push(f[0].to_string());
            v.flags.push(f[1].to_string());
        }
        for c in v.by_lower.values_mut() { c.sort_by(|a, b| b.1.total_cmp(&a.1)) }
        v
    }

    /// A hyphenated word the vocabulary lacks counts as its parts: evidence-based, Box-Anweisung.
    fn parts(&self, w: &str, out: &mut Vec<u32>) {
        for p in w.split('-').filter(|p| !p.is_empty()) {
            let low = p.to_lowercase();
            let low = self.spelling.get(&low).unwrap_or(&low);
            out.push(self.exact.get(p).copied().or_else(|| self.by_lower.get(low).map(|c| c[0].0)).unwrap_or(1));
        }
    }

    fn resolve(&self, toks: &[Tok], i: usize, w: &str) -> u32 {
        let low = w.to_lowercase();
        let cands = self.by_lower.get(&low);
        if count::initial(toks, i) && w.starts_with(|c: char| c.is_uppercase()) {
            if w != capitalise(&low) { if let Some(&id) = self.exact.get(w) { return id } }
            let Some(c) = cands else { return 1 };
            if c.len() == 1 { return c[0].0 }
            let next = count::next_key(toks, i);
            let score = |&(id, share): &(u32, f32)| {
                let form = &self.words[id as usize];
                let n = if *form == low || *form == capitalise(&low) { self.pairs.get(&count::pair_key(form, &next)).copied().unwrap_or(0) } else { 0 };
                n as f32 + 2.0 * share
            };
            return c.iter().max_by(|a, b| score(a).total_cmp(&score(b))).unwrap().0;
        }
        if let Some(&id) = self.exact.get(w) { return id }
        cands.map_or(1, |c| c[0].0)
    }

    /// Word ids of a sentence; `u32::MAX` where the context breaks.
    pub fn map_sentence(&self, toks: &[Tok], out: &mut Vec<u32>) {
        out.clear();
        for i in 0..toks.len() { self.map_token(toks, i, out) }
    }

    pub fn map_token(&self, toks: &[Tok], i: usize, out: &mut Vec<u32>) {
        {
            match toks[i] {
                Tok::Comma => out.push(3),
                Tok::Num => out.push(2),
                Tok::Break => out.push(u32::MAX),
                Tok::Word(w) => {
                    let standard = self.spelling.get(&w.to_lowercase()).map(|to| crate::spelling::recase(w, to));
                    let w = standard.as_deref().unwrap_or(w);
                    match self.resolve(toks, i, w) {
                        1 if w.contains('-') => self.parts(w, out),
                        id => out.push(id),
                    }
                }
            }
        }
    }
}

fn neighbours(german: bool) -> Map<char, Vec<char>> {
    let rows: [&str; 3] = if german { ["qwertzuiopü", "asdfghjklöä", "yxcvbnm"] } else { ["qwertyuiop", "asdfghjkl", "zxcvbnm"] };
    let grid: Vec<Vec<char>> = rows.iter().map(|r| r.chars().collect()).collect();
    let mut m: Map<char, Vec<char>> = Map::default();
    for (y, row) in grid.iter().enumerate() {
        for (x, &c) in row.iter().enumerate() {
            let e = m.entry(c).or_default();
            for (dy, dx) in [(0i32, -1i32), (0, 1), (-1, 0), (-1, 1), (1, -1), (1, 0)] {
                let (ny, nx) = (y as i32 + dy, x as i32 + dx);
                if let Some(n) = grid.get(ny as usize).and_then(|r| r.get(nx as usize)) { if ny >= 0 && nx >= 0 { e.push(*n) } }
            }
        }
    }
    for (a, b) in [('a', 'ä'), ('o', 'ö'), ('u', 'ü'), ('s', 'ß')] { m.entry(a).or_default().push(b); m.entry(b).or_default().push(a); }
    m
}

/// Spellings one slip away: a letter left out, doubled or added, two letters swapped, a neighbouring key.
fn slips(word: &str, alphabet: &[char], keys: &Map<char, Vec<char>>, mut f: impl FnMut(&str) -> bool) -> bool {
    let c: Vec<char> = word.chars().collect();
    let mut s = String::with_capacity(word.len() + 4);
    let mut check = |v: &[char], s: &mut String| { s.clear(); s.extend(v); f(s) };
    let mut v = Vec::with_capacity(c.len() + 1);
    for i in 0..c.len() {
        v.clear(); v.extend_from_slice(&c[..i]); v.extend_from_slice(&c[i + 1..]);
        if check(&v, &mut s) { return true }
        if i + 1 < c.len() {
            v.clear(); v.extend_from_slice(&c); v.swap(i, i + 1);
            if check(&v, &mut s) { return true }
        }
        for &a in keys.get(&c[i]).map(|v| v.as_slice()).unwrap_or(&[]) {
            v.clear(); v.extend_from_slice(&c); v[i] = a;
            if check(&v, &mut s) { return true }
        }
    }
    for i in 0..=c.len() {
        for &a in alphabet {
            v.clear(); v.extend_from_slice(&c[..i]); v.push(a); v.extend_from_slice(&c[i..]);
            if check(&v, &mut s) { return true }
        }
    }
    false
}

struct Lists { allow: Set<String>, short: Set<String>, block: Set<String>, unsuggested: Set<String>, abbreviations: Set<String>, foreign: Set<String>, places: Map<String, u64> }

pub fn place_names(lang: &str) -> Vec<String> { places(lang).into_keys().collect() }

/// Place names with their population.
fn places(lang: &str) -> Map<String, u64> {
    let path = corpora().join("lists/cities500.txt");
    let Ok(text) = std::fs::read_to_string(&path) else { eprintln!("no {}", path.display()); return Map::default() };
    let mut out: Map<String, u64> = Map::default();
    for l in text.lines() {
        let f: Vec<&str> = l.split('\t').collect();
        if f.len() < 15 { continue }
        let (name, country, population): (&str, &str, u64) = (f[1], f[8], f[14].parse().unwrap_or(0));
        let wanted = if lang == "de" { matches!(country, "DE" | "AT" | "CH" | "LI" | "LU") && population >= 2000 }
            else { matches!(country, "US" | "GB" | "IE" | "CA" | "AU" | "NZ") && population >= 20000 || f[7] == "PPLC" };
        if wanted && !name.contains(' ') && name.chars().all(|c| c.is_alphabetic() || c == '-') {
            let p = out.entry(name.to_string()).or_default();
            *p = (*p).max(population);
        }
    }
    out
}

fn load_lists(lang: &str) -> Lists {
    let d = data_dir();
    let set = |name: &str| -> Set<String> {
        let p = d.join(format!("{lang}_{name}.txt"));
        if p.exists() { list(&p).collect() } else { Set::default() }
    };
    let mut allow = set("allow");
    allow.extend(set("names"));
    Lists {
        allow, short: list(&d.join(format!("{lang}_short.txt"))).flat_map(|l| l.split(' ').map(String::from).collect::<Vec<_>>()).collect(), block: set("block").into_iter().map(|w| w.to_lowercase()).collect(),
        unsuggested: set("unsuggested").into_iter().map(|w| w.to_lowercase()).collect(),
        abbreviations: set("abbreviations"), foreign: set("foreign").into_iter().map(|w| w.to_lowercase()).collect(),
        places: places(lang),
    }
}

fn number(name: &str, default: f64) -> f64 { std::env::var(name).ok().and_then(|v| v.parse().ok()).unwrap_or(default) }

/// Cuts the full list to the size a pack can afford. A rare compound goes first when the decoder
/// can put it together itself from a modifier and a head.
pub fn trim(lang: &str) {
    let german = lang == "de";
    let target = number("VOCAB", if german { 250_000.0 } else { 100_000.0 }) as usize;
    let common = number("COMPOUND_MIN", 1000.0);
    let dir = work(lang);
    let compounds: Set<String> = std::fs::read_to_string(dir.join("compounds.txt")).unwrap_or_default().lines().map(String::from).collect();
    let allow = load_lists(lang).allow;
    let (mut kept, mut dropped) = (0, 0);
    write_atomic(&dir.join("vocab.tsv"), |f| {
        for l in read_text(&dir.join("vocab.full.tsv")).lines() {
            let c: Vec<&str> = l.split('\t').collect();
            let must = allow.contains(c[0]) || c[1].contains('A') && c[0].ends_with('.');
            // Typed with ss, a ß is only found in whole words, not in the parts of a compound.
            let buildable = compounds.contains(c[0]) && !c[0].contains('ß');
            if !must && c[2].parse::<f64>().unwrap() < common && buildable { dropped += 1; continue }
            if kept >= target && !must { continue }
            kept += 1;
            writeln!(f, "{l}").unwrap();
        }
    });
    println!("{kept} words, {dropped} rare compounds left to the decoder");
}

/// Picks the words of a pack from the spelling statistics: real words only, casings that are
/// legitimate and common, the target number of forms, most frequent first.
pub fn build(lang: &str) {
    let german = lang == "de";
    let target = 400_000;
    let forms = count::load_forms(lang);
    let lex = Lexicon::load(lang);
    let other = Lexicon::load(if german { "en" } else { "de" });
    let lists = load_lists(lang);
    let t = forms.tokens;
    let spoken = (t[0] + t[1] + t[2]) as f64;
    let weights = [1.0, 1.0, 1.0, 0.5 * spoken / t[3].max(1) as f64];
    println!("tokens {:?}, web weight {:.3}", t, weights[3]);
    let w = |s: &Stat, mid: bool| -> f64 { (0..4).map(|k| weights[k] * if mid { s.mid[k] } else { s.init[k] } as f64).sum() };

    let mut groups: Map<String, Vec<(String, Stat)>> = Map::default();
    for (f, s) in &forms.stats { groups.entry(f.to_lowercase()).or_default().push((f.clone(), *s)) }
    for a in lists.allow.iter().chain(&lists.abbreviations).chain(lists.places.keys()) {
        let g = groups.entry(a.to_lowercase()).or_default();
        if !g.iter().any(|x| &x.0 == a) { g.push((a.clone(), Stat::default())) }
    }
    let freq: Map<&str, f64> = groups.iter().map(|(k, g)| (k.as_str(), g.iter().map(|x| w(&x.1, true) + w(&x.1, false)).sum())).collect();
    let keys = neighbours(german);
    let forbidden: Set<String> = lex.forbidden.iter().map(|f| f.to_lowercase()).collect();
    let alphabet: Vec<char> = if german { "abcdefghijklmnopqrstuvwxyzäöüß'-".chars().collect() } else { "abcdefghijklmnopqrstuvwxyz'-".chars().collect() };

    let mut chosen: Vec<(String, String, f64, f32)> = vec![];
    let mut rejected: Vec<(f64, String, &str)> = vec![];
    let mut review: Vec<(f64, String, String, f64, bool)> = vec![];
    for (low, group) in &groups {
        let total: f64 = freq[low.as_str()];
        let e = lex.get(low);
        let blocked = lists.block.contains(low);
        let old_spelling = german && (low.contains('ß') && !e.strong() && lex.strong(&low.replace('ß', "ss")) || forbidden.contains(low) && !e.strong());
        let foreign_lower = if german { other.get(low).strong() && !e.strong() } else { other.get(low).strong() && !e.strong() && !e.weak_lower };
        // A slip of a much more frequent word blocks the correction to it. Dictionary stems and
        // words Tatoeba's edited sentences use are trusted; affix-built forms only up to a point.
        let tatoeba: u32 = group.iter().map(|x| x.1.mid[1] + x.1.init[1]).sum();
        // Spoken apocope ("ich find", "ich glaub") and "'s" forms ("wenn's") are German, whatever English says.
        let apocope = |w: &str| lex.strong(&format!("{w}e"));
        let colloquial = german && (apocope(low) || low.strip_suffix("'s").is_some_and(|s| lex.strong(s) || apocope(s)));
        let neighbour: std::cell::OnceCell<(f64, String)> = std::cell::OnceCell::new();
        let typo = |f: f64, ratio: f64| {
            let best = neighbour.get_or_init(|| {
                let mut best = (0f64, String::new());
                slips(low, &alphabet, &keys, |v| {
                    if v != low && (lex.strong(v) || lists.allow.contains(v)) {
                        let n = freq.get(v).copied().unwrap_or(0.0);
                        if n > best.0 { best = (n, v.to_string()) }
                    }
                    false
                });
                best
            });
            best.0 >= ratio * f + 50.0
        };
        let mut cands: Vec<(String, f64, f64, bool)> = vec![];
        for (form, s) in group {
            let (mid, all) = (w(s, true), w(s, true) + w(s, false));
            let is_lower = *form == *low;
            let is_cap = *form == capitalise(low);
            let allowed = lists.allow.contains(form) || lists.abbreviations.contains(form) || lists.places.get(form).is_some_and(|&p| p >= 50_000);
            let place = lists.places.contains_key(form);
            let web = (s.mid[2] + s.mid[3] + s.init[2] + s.init[3]) as f64;
            let spoken_count = (s.mid[0] + s.mid[1] + s.init[0] + s.init[1]) as f64;
            let dictionary = if is_lower { e.lower } else if is_cap { e.capital } else { lex.mixed.get(low).is_some_and(|m| m == form) };
            let length = form.chars().count();
            let acronym = length > 1 && form.chars().all(|c| c.is_uppercase());
            // A rare short word catches the typos of every common one around it.
            let short = match length {
                0..=2 => !lists.short.contains(form),
                3 => mid < if acronym || !dictionary { 3000.0 } else { 300.0 },
                4 => mid < if acronym { 1000.0 } else if !dictionary { 300.0 } else { 0.0 },
                _ => mid < if form.contains('-') { 300.0 } else if form.ends_with("'s") && (!german || !is_lower) { 300.0 } else { 0.0 },
            };
            let sane = !form.contains("--") && !form.ends_with('.') || lists.abbreviations.contains(form);
            let known_elsewhere = if is_lower { other.get(low).lower } else if is_cap { other.get(low).capital } else { other.mixed.get(low).is_some_and(|m| m == form) };
            // Three in a row is right where two parts meet: Schifffahrt, Fitnessstudio.
            let letters: Vec<char> = low.chars().collect();
            let joint = |c: char| german && !is_lower && "flmnprst".contains(c);
            let repeats = letters.windows(3).any(|x| x[0] == x[1] && x[1] == x[2] && !joint(x[0])) || letters.windows(4).any(|x| x.iter().all(|&c| c == x[0]));
            let reason = if allowed { None }
                else if blocked { Some("blocked") }
                else if old_spelling { Some("old spelling") }
                else if !sane || repeats { Some("malformed") }
                else if short { Some("too rare for its kind") }
                else if place { if typo(total, 300.0) { Some("slip") } else { None } }
                else if dictionary {
                    if german && is_lower && other.get(low).strong() && lists.foreign.contains(low) { Some("foreign") }
                    else if !e.stem && typo(total, 1000.0) { Some("slip") }
                    else { None }
                }
                else if is_lower && foreign_lower && !colloquial { Some("foreign") }
                else if !is_lower && !is_cap && !(mid >= 300.0 && form.chars().filter(|c| c.is_uppercase()).count() <= 4) { Some("odd casing") }
                else if lists.foreign.contains(low) { Some("foreign") }
                else if is_lower && !(web >= 40.0 && spoken_count >= 20.0 || (e.weak_lower || colloquial) && web + spoken_count >= 20.0 || spoken_count >= 1500.0) { Some("rare") }
                else if !is_lower && !(web >= 8.0 && all >= 25.0 || spoken_count >= 1500.0) { Some("rare") }
                else if typo(total, if known_elsewhere { 1000.0 } else if tatoeba >= 10 { 300.0 } else { 50.0 }) { Some("slip") }
                else { None };
            if let Some(r) = reason { if all > 0.0 { rejected.push((all, form.clone(), r)) } }
            cands.push((form.clone(), mid, all, reason.is_none()));
        }
        if cands.iter().any(|c| c.3) && !group.iter().any(|x| lists.allow.contains(&x.0)) && typo(total, 40.0) {
            review.push((neighbour.get().unwrap().0 / total, low.clone(), neighbour.get().unwrap().1.clone(), total, e.stem));
        }
        let valid: Vec<&(String, f64, f64, bool)> = cands.iter().filter(|c| c.3).collect();
        if valid.is_empty() { continue }
        let mid_total: f64 = valid.iter().map(|c| c.1).sum();
        let primary = if mid_total > 0.0 { valid.iter().max_by(|a, b| a.1.total_cmp(&b.1)).unwrap() }
            else { valid.iter().find(|c| *c.0 == capitalise(low) && e.capital && !e.lower).or_else(|| valid.iter().find(|c| c.0 == *low)).unwrap_or(&valid[0]) };
        let mut keep: Vec<(&String, f64)> = vec![];
        for c in &valid {
            let share = if mid_total > 0.0 { c.1 / mid_total } else if std::ptr::eq(*c, *primary) { 1.0 } else { 0.0 };
            let lexical = if c.0 == *low { e.lower } else if *c.0 == capitalise(low) { e.capital } else { true };
            let wanted = std::ptr::eq(*c, *primary) || lists.allow.contains(&c.0) || lists.abbreviations.contains(&c.0)
                || (share >= 0.01 && c.1 >= 20.0 && lexical) || (share >= 0.25 && c.1 >= 200.0);
            if wanted { keep.push((&c.0, share.max(0.02))) }
        }
        let sum: f64 = keep.iter().map(|k| k.1).sum();
        for (form, share) in keep {
            let mut flags = String::new();
            if form.starts_with(|c: char| c.is_uppercase()) { flags.push('N') }
            if lists.unsuggested.contains(low) || (!german && e.offensive) { flags.push('X') }
            let acronym = form.chars().count() >= 2 && form.chars().all(|c| c.is_uppercase());
            if lists.abbreviations.contains(form) || acronym { flags.push('A') }
            let score = (total * share / sum).max(if lists.allow.contains(form) { 0.5 } else { 0.0 });
            if score > 0.0 { chosen.push((form.clone(), flags, score, (share / sum) as f32)) }
        }
    }
    chosen.sort_by(|a, b| b.2.total_cmp(&a.2).then_with(|| a.0.cmp(&b.0)));
    let must: Vec<_> = chosen.iter().skip(target).filter(|c| lists.allow.contains(&c.0) || lists.abbreviations.contains(&c.0)).cloned().collect();
    chosen.truncate(target);
    chosen.extend(must);
    let dir = work(lang);
    write_atomic(&dir.join("vocab.full.tsv"), |f| for (form, flags, score, share) in &chosen { writeln!(f, "{form}\t{flags}\t{score:.1}\t{share:.3}").unwrap() });
    rejected.sort_by(|a, b| b.0.total_cmp(&a.0));
    write_atomic(&dir.join("rejected.tsv"), |f| for (n, form, r) in rejected.iter().take(5000) { writeln!(f, "{form}\t{r}\t{n:.0}").unwrap() });
    review.sort_by(|a, b| b.3.total_cmp(&a.3));
    write_atomic(&dir.join("review.tsv"), |f| for (r, low, near, n, stem) in &review { writeln!(f, "{low}\t{near}\t{r:.0}\t{n:.0}\t{stem}").unwrap() });
    println!("{} words (rarest {:.1}), {} capitalised", chosen.len(), chosen[target.min(chosen.len()) - 1].2, chosen.iter().filter(|c| c.1.contains('N')).count());
}

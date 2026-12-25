use crate::util::*;
use std::path::Path;

/// Spellings a dictionary vouches for, by lowercase form.
#[derive(Default, Clone, Copy, PartialEq)]
pub struct Entry {
    /// Hunspell knows it lowercase / capitalised / in another casing (WhatsApp, USA).
    pub lower: bool,
    pub capital: bool,
    pub other: bool,
    /// Only the noisier word list knows it, lowercase / capitalised.
    pub weak_lower: bool,
    pub weak_capital: bool,
    /// Hunspell knows it but never offers it.
    pub offensive: bool,
    /// Listed as a stem, not only built by an affix rule.
    pub stem: bool,
}
impl Entry {
    pub fn strong(&self) -> bool { self.lower || self.capital || self.other }
}

#[derive(Default)]
pub struct Lexicon {
    pub entries: Map<String, Entry>,
    pub mixed: Map<String, String>,
    pub forbidden: Set<String>,
    /// German stems Hunspell lets begin a compound ("geburts", "haus"), lowercase.
    pub compound_begin: Set<String>,
    /// Every form of the words that may end one, many of which are no words alone ("nahme"), lowercase.
    compound_end: Set<String>,
}

struct Rule { strip: String, add: String, condition: Vec<(bool, Vec<char>)>, cross: bool }

fn parse_condition(s: &str) -> Vec<(bool, Vec<char>)> {
    let mut out = vec![];
    let mut it = s.chars();
    while let Some(c) = it.next() {
        match c {
            '.' => out.push((true, vec![])),
            '[' => {
                let mut set: Vec<char> = it.by_ref().take_while(|&c| c != ']').collect();
                let negated = set.first() == Some(&'^');
                if negated { set.remove(0); }
                out.push((negated, set));
            }
            c => out.push((false, vec![c])),
        }
    }
    out
}

fn matches(condition: &[(bool, Vec<char>)], chars: &[char]) -> bool {
    chars.len() >= condition.len() && condition.iter().zip(chars).all(|((neg, set), c)| set.contains(c) != *neg)
}

struct Affixes { prefixes: Map<char, Vec<Rule>>, suffixes: Map<char, Vec<Rule>> }

impl Affixes {
    fn parse(text: &str) -> Affixes {
        let mut a = Affixes { prefixes: Map::default(), suffixes: Map::default() };
        let mut cross: Map<(bool, char), bool> = Map::default();
        for line in text.lines() {
            let f: Vec<&str> = line.split_whitespace().collect();
            if f.len() < 4 || (f[0] != "SFX" && f[0] != "PFX") { continue }
            let (suffix, flag) = (f[0] == "SFX", f[1].chars().next().unwrap());
            if (f[2] == "Y" || f[2] == "N") && f[3].parse::<u32>().is_ok() && f.len() == 4 {
                cross.insert((suffix, flag), f[2] == "Y");
                continue;
            }
            // Continuation classes only build compound parts.
            if f[3].contains('/') { continue }
            let zero = |s: &str| if s == "0" { String::new() } else { s.to_string() };
            let rule = Rule {
                strip: zero(f[2]), add: zero(f[3]), condition: parse_condition(f.get(4).unwrap_or(&".")),
                cross: cross.get(&(suffix, flag)).copied().unwrap_or(false),
            };
            (if suffix { &mut a.suffixes } else { &mut a.prefixes }).entry(flag).or_default().push(rule);
        }
        a
    }

    fn expand(&self, stem: &str, flags: &str, mut emit: impl FnMut(String)) {
        emit(stem.to_string());
        let chars: Vec<char> = stem.chars().collect();
        let mut suffixed = vec![];
        for f in flags.chars() {
            for r in self.suffixes.get(&f).into_iter().flatten() {
                let n = r.condition.len();
                if chars.len() < n || !matches(&r.condition, &chars[chars.len() - n..]) { continue }
                if let Some(base) = stem.strip_suffix(r.strip.as_str()) {
                    let form = format!("{base}{}", r.add);
                    if r.cross { suffixed.push(form.clone()) }
                    emit(form);
                }
            }
        }
        for f in flags.chars() {
            for r in self.prefixes.get(&f).into_iter().flatten() {
                if !matches(&r.condition, &chars) { continue }
                if let Some(base) = stem.strip_prefix(r.strip.as_str()) { emit(format!("{}{base}", r.add)) }
                if r.cross && r.strip.is_empty() {
                    for s in &suffixed { emit(format!("{}{s}", r.add)) }
                }
            }
        }
    }
}

pub fn capitalised(s: &str) -> bool { s.chars().next().is_some_and(|c| c.is_uppercase()) }

pub fn capitalise(s: &str) -> String {
    let mut c = s.chars();
    c.next().map(|f| f.to_uppercase().collect::<String>() + c.as_str()).unwrap_or_default()
}

impl Lexicon {
    fn add_strong(&mut self, form: &str, offensive: bool, stem: bool) {
        let low = form.to_lowercase();
        let e = self.entries.entry(low.clone()).or_default();
        e.stem |= stem;
        if form == low { e.lower = true }
        else if form == capitalise(&low) { e.capital = true }
        else { e.other = true; self.mixed.insert(low, form.to_string()); }
        e.offensive |= offensive;
    }

    fn add_hunspell(&mut self, aff: &str, dic: &str, german: bool) {
        let affixes = Affixes::parse(aff);
        for line in dic.lines().skip(1) {
            let line = line.trim_start_matches('\u{feff}');
            if line.starts_with(['#', '\t', ' ']) || line.is_empty() { continue }
            let (stem, flags) = line.split_whitespace().next().unwrap().split_once('/').unwrap_or((line.trim(), ""));
            if stem.chars().any(|c| c.is_ascii_digit() || c == '.') { continue }
            if german {
                if flags.contains('d') { self.forbidden.insert(stem.to_string()); continue }
                if flags.contains(['k', 'j', 'x']) { self.compound_begin.insert(stem.to_lowercase()); }
                if flags.contains('z') { affixes.expand(stem, flags, |f| { self.compound_end.insert(f.to_lowercase()); }) }
                if flags.contains(['o', 'h']) { continue }
            }
            let offensive = !german && flags.contains('!');
            affixes.expand(stem, flags, |f| self.add_strong(&f, offensive, f == stem));
        }
    }

    fn add_weak_form(&mut self, w: &str) {
        let low = w.to_lowercase();
        let e = self.entries.entry(low.clone()).or_default();
        if w == low { e.weak_lower = true } else { e.weak_capital = true }
    }

    fn add_weak(&mut self, path: &Path) {
        for w in read_text(path).lines() {
            let w = w.trim();
            if !w.is_empty() { self.add_weak_form(w) }
        }
    }

    pub fn load(lang: &str) -> Lexicon {
        let dir = corpora().join("lists");
        let mut l = Lexicon::default();
        if lang == "de" {
            l.add_hunspell(&read_latin1(&dir.join("de_DE.aff")), &read_latin1(&dir.join("de_DE.dic")), true);
            l.add_weak(&dir.join("wortliste.txt"));
        } else {
            for v in ["en_US", "en_GB"] {
                l.add_hunspell(&read_text(&dir.join(format!("{v}.aff"))), &read_text(&dir.join(format!("{v}.dic"))), false);
            }
            l.add_weak(&dir.join("words_alpha.txt"));
        }
        l
    }

    pub fn get(&self, lower: &str) -> Entry { self.entries.get(lower).copied().unwrap_or_default() }
    pub fn strong(&self, lower: &str) -> bool { self.get(lower).strong() }

    /// Built by Hunspell's rules from several of its words: Fuß|matte, Maß|nahme.
    pub fn compound(&self, lower: &str) -> bool {
        splits(lower, 2).any(|(first, rest)| self.compound_begin.contains(first) && (self.compound_end.contains(rest) || self.compound(rest)))
    }

    /// Several words in a row, also where Hunspell allows no compound: darüber|hinaus.
    pub fn joined(&self, lower: &str) -> bool {
        let part = |w: &str| self.strong(w) || self.compound_begin.contains(w) || self.compound_end.contains(w);
        splits(lower, 3).any(|(first, rest)| part(first) && (part(rest) || self.joined(rest)))
    }
}

fn splits(w: &str, min: usize) -> impl Iterator<Item = (&str, &str)> {
    w.char_indices().skip(min).map(|(i, _)| w.split_at(i)).filter(move |s| s.1.chars().count() >= min)
}

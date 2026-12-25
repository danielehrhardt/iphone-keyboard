use crate::lexicon::*;
use crate::util::*;
use std::cell::RefCell;
use std::io::{Read, Write};

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Source { Subtitles, Tatoeba, Web }

pub struct Cleaner {
    pub german: bool,
    own: Lexicon,
    other: Lexicon,
    /// What bench/ holds; never trained on, whatever the cleaning rules become.
    reserved: Set<u64>,
}

pub struct Sentence { pub text: String, pub key: u64, pub words: usize }

const NOISE: &[&str] = &[
    "♪", "♫", "\u{fffd}", "www.", "http", "@", ".com", ".de ", ".org", ".net", "untertitel", "subtitle", "opensubtitles",
    "übersetzt von", "übersetzung:", "synced", "synchro:", "transcript", "copyright", "©", "ripped", "resync", "encoded by",
    "caption", "swr 20", "zdf 20", "funk, 20", "lorem ipsum", "javascript", "cookies",
];

const ABBREVIATIONS_DE: &[&str] = &[
    "z.b", "z", "b", "d.h", "d", "h", "u.a", "u", "a", "o.ä", "i.d.r", "s.o", "s.u", "usw", "bzw", "etc", "ca", "dr", "prof", "nr", "str",
    "evtl", "ggf", "inkl", "vgl", "zzgl", "bsp", "mio", "mrd", "mr", "mrs", "ms", "st", "sog", "max", "min", "tel", "abs", "art",
    "hr", "fr", "jh", "geb", "gest", "bspw", "allg", "insb", "exkl", "zz", "co", "jr", "sr", "lt", "vs", "ing", "dipl", "med", "kap",
    "aug", "sept", "okt", "nov", "dez", "jan", "feb", "apr",
];
const ABBREVIATIONS_EN: &[&str] = &[
    "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "etc", "approx", "inc", "ltd", "co", "dept", "est", "fig", "vol", "misc",
    "govt", "gen", "col", "lt", "sgt", "capt", "rev", "hon", "e.g", "i.e", "a.m", "p.m", "u.s", "u.k", "no", "ave", "blvd", "mt", "ft",
    "jan", "feb", "aug", "sept", "oct", "nov", "dec", "d.c", "ph.d",
];

const OLD_SPELLINGS: &[(&str, &str)] = &[
    ("tip", "Tipp"), ("tips", "Tipps"), ("stop", "stopp"), ("känguruh", "Känguru"), ("behende", "behände"), ("gemse", "Gämse"),
    ("quentchen", "Quäntchen"), ("überschwenglich", "überschwänglich"), ("roheit", "Rohheit"), ("zäheit", "Zähheit"),
    ("belemmert", "belämmert"), ("zierat", "Zierrat"), ("mop", "Mopp"), ("tolpatsch", "Tollpatsch"),
    ("spazierengehen", "spazieren gehen"), ("radfahren", "Rad fahren"),
    ("eislaufen", "Eis laufen"), 
    ("wieviel", "wie viel"), ("wieviele", "wie viele"), ("zuviel", "zu viel"), ("zuwenig", "zu wenig"),
    ("garnicht", "gar nicht"), ("garnichts", "gar nichts"), 
    ("aufwiedersehen", "auf Wiedersehen"), ("auwiedersehen", "auf Wiedersehen"),
];

fn is_letter(c: char) -> bool { c.is_alphabetic() }

/// What people type on a keyboard for Western Europe; anything else marks broken or foreign text.
fn acceptable(c: char) -> bool {
    matches!(c, ' '..='~' | 'À'..='Ö' | 'Ø'..='ö' | 'ø'..='ſ' | '€' | '£' | '°' | '§' | '–' | '—' | '…' | '’' | '‘' | '“' | '”' | '„' | '‚' | '«' | '»' | '‹' | '›' | '´' | '\u{a0}' | '\u{ad}' | '½' | '²' | '•' | '·')
}

fn compose(c: char, mark: char) -> Option<char> {
    let table: &[(char, &str, &str)] = &[
        ('\u{308}', "aouAOUei", "äöüÄÖÜëï"), ('\u{301}', "aeiouAEIOU", "áéíóúÁÉÍÓÚ"),
        ('\u{300}', "aeiouAEIOU", "àèìòùÀÈÌÒÙ"), ('\u{302}', "aeiouAEIOU", "âêîôûÂÊÎÔÛ"),
    ];
    let (_, from, to) = table.iter().find(|t| t.0 == mark)?;
    to.chars().nth(from.chars().position(|f| f == c)?)
}

fn is_emoji(c: char) -> bool {
    matches!(c as u32, 0x1F000..=0x1FAFF | 0x2600..=0x27BF | 0x2B00..=0x2BFF | 0xFE00..=0xFE0F | 0x200B..=0x200D | 0x2190..=0x21FF | 0xE0000..=0xE007F)
}

/// One line of plain text: markup, stage directions and quotes gone, one kind of apostrophe,
/// dash and ellipsis.
fn normalise(line: &str, out: &mut String) -> bool {
    out.clear();
    let (mut depth, mut close) = (0, ' ');
    for c in line.chars() {
        if depth > 0 {
            if c == close { depth = 0 }
            continue;
        }
        match c {
            '<' => { depth = 1; close = '>' }
            '{' => { depth = 1; close = '}' }
            '[' => { depth = 1; close = ']' }
            '(' => { depth = 1; close = ')' }
            '"' | '“' | '”' | '„' | '‚' | '«' | '»' | '‹' | '›' | '\u{ad}' | '\u{feff}' | '•' => {}
            '’' | '‘' | '´' | '`' => out.push('\''),
            '…' => out.push_str("..."),
            '—' => out.push('–'),
            '\t' | '\u{a0}' | '\u{2009}' | '\u{202f}' | '\u{3000}' => out.push(' '),
            '\u{2010}' | '\u{2011}' => out.push('-'),
            '\u{300}'..='\u{308}' => match out.pop().and_then(|p| compose(p, c)) { Some(x) => out.push(x), None => return false },
            c if is_emoji(c) => {}
            c if acceptable(c) => out.push(c),
            _ => return false,
        }
    }
    true
}

pub fn key_of(sentence: &str) -> (u64, usize) {
    let (mut key, mut words) = (String::with_capacity(sentence.len()), 0);
    let mut inside = false;
    for c in sentence.chars() {
        if c.is_alphanumeric() {
            if !inside { words += 1; key.push(' '); inside = true }
            if c == 'ß' { key.push_str("ss") } else { key.extend(c.to_lowercase()) }
        } else if c != '\'' { inside = false }
    }
    (stable_hash(&key), words)
}

/// Splits after `. ! ? …` when a new sentence plausibly follows.
fn split_sentences<'a>(text: &'a str, abbreviations: &[&str], out: &mut Vec<&'a str>) {
    let b = text.as_bytes();
    let (mut start, mut i) = (0, 0);
    while i < b.len() {
        if !matches!(b[i], b'.' | b'!' | b'?') { i += 1; continue }
        let mark = i;
        while i < b.len() && matches!(b[i], b'.' | b'!' | b'?') { i += 1 }
        if i == b.len() { break }
        if b[i] != b' ' { continue }
        let next = text[i..].trim_start_matches([' ', '-', '–']);
        let Some(first) = next.chars().next() else { break };
        if !(first.is_uppercase() || first.is_ascii_digit()) { continue }
        if b[mark] == b'.' && i - mark == 1 {
            let before = text[start..mark].rsplit(' ').next().unwrap_or("");
            let low = before.to_lowercase();
            if low.is_empty() || low.ends_with(|c: char| c.is_ascii_digit()) || abbreviations.contains(&low.as_str())
                || (low.chars().count() == 1) { continue }
        }
        out.push(text[start..i].trim());
        start = i + (text.len() - i - next.len());
        i = start;
    }
    let tail = text[start..].trim();
    if !tail.is_empty() { out.push(tail) }
}

thread_local! {
    static MEMO: RefCell<Map<String, String>> = RefCell::new(Map::default());
}

impl Cleaner {
    pub fn new(lang: &str) -> Cleaner {
        let german = lang == "de";
        let bench = |kind: &str| std::fs::read_to_string(corpora().join(format!("bench/{lang}_{kind}.txt"))).unwrap_or_default();
        let reserved = [bench("sentences"), bench("heldout")].iter().flat_map(|t| t.lines().map(|l| key_of(l).0)).collect();
        Cleaner { german, own: Lexicon::load(lang), other: Lexicon::load(if german { "en" } else { "de" }), reserved }
    }

    fn known(&self, lower: &str) -> bool { self.own.strong(lower) }

    /// Repairs what subtitle OCR, pre-1996 spelling and keyboards without umlauts did to a word.
    fn repair(&self, word: &str) -> String {
        let mut w = word.to_string();
        let mut low = w.to_lowercase();
        if self.known(&low) && !(self.german && low == "lm") { return w }
        // l/I look-alikes: "lch", "aIles", "Ieben"
        let ch: Vec<char> = w.chars().collect();
        if ch.len() > 1 && ch.iter().skip(1).any(|&c| c.is_lowercase()) && ch[1..].contains(&'I') {
            let fixed: String = std::iter::once(ch[0]).chain(ch.windows(2).map(|p| if p[1] == 'I' && p[0] != '-' { 'l' } else { p[1] })).collect();
            if self.known(&fixed.to_lowercase()) || !w.starts_with("Mc") { w = fixed; low = w.to_lowercase() }
        }
        if let Some(rest) = w.strip_prefix('l') {
            let next = rest.chars().next();
            if next.is_some_and(|c| "bcdfghjkmnpqrstvwxz'".contains(c)) || rest.is_empty() {
                let fixed = format!("I{rest}");
                if self.known(&fixed.to_lowercase()) { return fixed }
            }
        } else if let Some(rest) = w.strip_prefix('I') {
            let fixed = format!("l{rest}");
            if rest.len() > 1 && !self.known(&low) && self.own.get(&fixed).lower { return fixed }
        }
        if self.known(&low) { return w }
        if self.german {
            let variants: [&[(&str, &str)]; 4] = [
                &[("ß", "ss")], &[("ae", "ä"), ("oe", "ö"), ("ue", "ü"), ("Ae", "Ä"), ("Oe", "Ö"), ("Ue", "Ü")],
                &[("ss", "ß")], &[("ae", "ä"), ("oe", "ö"), ("ue", "ü"), ("Ae", "Ä"), ("Oe", "Ö"), ("Ue", "Ü"), ("ss", "ß")],
            ];
            for v in variants {
                let mut x = w.clone();
                for (from, to) in v { if x.contains(from) { x = x.replace(from, to) } }
                if x != w && self.known(&x.to_lowercase()) { return x }
            }
            if let Some(new) = OLD_SPELLINGS.iter().find(|o| o.0 == low).map(|o| o.1) {
                return if capitalised(&w) { capitalise(new) } else { new.to_string() };
            }
            // Schiffahrt → Schifffahrt
            let ch: Vec<char> = w.chars().collect();
            for i in 1..ch.len().saturating_sub(1) {
                if ch[i] == ch[i - 1] && "fklmnprt".contains(ch[i]) && ch[i + 1] != ch[i] {
                    let x: String = ch[..i].iter().chain(&ch[i - 1..]).collect();
                    if self.known(&x.to_lowercase()) { return x }
                }
            }
            for (from, to) in [("rauh", "rau"), ("plazier", "platzier"), ("numerier", "nummerier"), ("greul", "gräul"), ("tolpatsch", "tollpatsch"), ("stengel", "stängel"), ("schneuz", "schnäuz")] {
                if low.contains(from) {
                    let x = low.replace(from, to);
                    if self.known(&x) { return if capitalised(&w) { capitalise(&x) } else { x } }
                }
            }
            // Compounds the dictionary doesn't list: the parts tell ("Entschlußkraft").
            if w.contains('ß') {
                for part in ["schuß", "schluß", "fluß", "kuß", "nuß", "paß", "schloß", "prozeß", "kongreß", "streß", "boß", "faß", "haß", "riß", "biß",
                             "baß", "muß", "daß", "gewiß", "eßt", "läßt", "bewußt", "mißt", "miß", "wußt", "mußt", "häßlich", "gräßlich", "verläßlich",
                             "vergeß", "vergiß", "schuß", "guß", "genuß", "küßt", "paßt", "faßt", "laß", "ausschuß", "abriß", "imbiß", "eßbar", "nußknacker"] {
                    if low.contains(part) && !low.contains("spaß") && !low.contains("maß") && !low.contains("fuß") && !low.contains("gruß") {
                        return w.replace('ß', "ss");
                    }
                }
            }
        }
        // "Neiiin", "Sooooo"
        let ch: Vec<char> = w.chars().collect();
        if ch.windows(3).any(|t| t[0] == t[1] && t[1] == t[2]) {
            for keep in [1, 2] {
                let mut x: Vec<char> = vec![];
                for &c in &ch { if x.len() < keep || !x[x.len() - keep..].iter().all(|&p| p == c) { x.push(c) } }
                let x: String = x.into_iter().collect();
                if self.known(&x.to_lowercase()) { return x }
            }
        }
        // "I-Ich", "w-was"
        if let Some((_, last)) = w.rsplit_once('-') {
            let stutter = w.split('-').all(|p| !p.is_empty() && p.len() <= last.len() && last.to_lowercase().starts_with(&p.to_lowercase()));
            if stutter && self.known(&last.to_lowercase()) { return if capitalised(&w) && !capitalised(last) { capitalise(last) } else { last.to_string() } }
        }
        w
    }

    /// Repairs every word of a sentence and checks that it is text of this language.
    fn rewrite(&self, text: &str) -> Option<String> {
        let mut out = String::with_capacity(text.len() + 8);
        let (mut lower, mut unknown, mut own_only, mut other_only, mut words) = (0, 0, 0, 0, 0);
        let (mut previous, mut before) = (String::new(), String::new());
        let mut noun_lower = 0;
        let mut i = 0;
        let bytes = text.as_bytes();
        while i < bytes.len() {
            let rest = &text[i..];
            let c = rest.chars().next().unwrap();
            if !is_letter(c) { out.push(c); i += c.len_utf8(); continue }
            let mut end = 0;
            let mut it = rest.char_indices().peekable();
            while let Some((p, c)) = it.next() {
                let joins = matches!(c, '\'' | '-') && it.peek().is_some_and(|n| is_letter(n.1));
                if !(is_letter(c) || joins) { break }
                end = p + c.len_utf8();
            }
            let word = &rest[..end];
            i += end;
            let mut fixed = MEMO.with(|m| {
                let mut m = m.borrow_mut();
                if let Some(f) = m.get(word) { return f.clone() }
                let f = self.repair(word);
                if m.len() < 3_000_000 { m.insert(word.to_string(), f.clone()); }
                f
            });
            if self.german { self.reform(&before, &previous, &mut fixed) }
            let low = fixed.to_lowercase();
            let (a, b) = (self.own.get(&low), self.other.get(&low));
            words += 1;
            if a.strong() && !b.strong() { own_only += 1 }
            if b.strong() && !a.strong() && low.len() > 1 { other_only += 1 }
            if !capitalised(&fixed) {
                lower += 1;
                if !a.strong() && !a.weak_lower && !a.weak_capital && !low.contains(['\'', '-']) { unknown += 1 }
                if self.german && a.capital && !a.lower && !a.weak_lower && !previous.is_empty() { noun_lower += 1 }
            }
            out.push_str(&fixed);
            before = std::mem::replace(&mut previous, low);
        }
        if noun_lower > 0 { return None }
        if words == 0 || other_only > own_only && (other_only > 1 || words <= 2) { return None }
        if lower >= 2 && unknown * 2 > lower { return None }
        if lower >= 4 && unknown * 3 > lower { return None }
        Some(out)
    }

    /// 1996/2006 capitalisation that depends on the word before.
    fn reform(&self, before: &str, previous: &str, word: &mut String) {
        let capital = match word.as_str() {
            "abend" | "nacht" | "mittag" | "nachmittag" | "vormittag" => matches!(previous, "heute" | "gestern" | "morgen" | "vorgestern" | "übermorgen"),
            "morgen" => matches!(previous, "heute" | "gestern"),
            "voraus" | "übrigen" | "allgemeinen" | "wesentlichen" | "folgenden" => previous == "im",
            "deutsch" | "englisch" | "französisch" | "spanisch" | "türkisch" | "italienisch" => matches!(previous, "auf" | "in"),
            _ => false,
        };
        if capital { *word = capitalise(word) }
        let tun = |w: &str| matches!(w, "tut" | "tat" | "tun" | "täte" | "tät" | "getan" | "tue" | "taten");
        if word == "Leid" && (tun(previous) || tun(before) && matches!(previous, "mir" | "dir" | "uns" | "euch" | "ihm" | "ihr" | "ihnen" | "es" | "so" | "echt" | "wirklich" | "sehr")) {
            *word = "leid".into()
        }
    }

    pub fn clean(&self, raw: &str, source: Source, scratch: &mut String, out: &mut Vec<Sentence>) {
        let low = raw.to_lowercase();
        let trimmed = raw.trim_start();
        if NOISE.iter().any(|n| low.contains(n)) || trimmed.starts_with(['#', '*', '~', '|', '>']) { return }
        if !normalise(raw, scratch) { return }
        let mut text = scratch.trim();
        if source == Source::Subtitles {
            // "FRAU: Komm!" and "- Komm!"
            text = text.trim_start_matches(['-', '–', ' ', '\'']);
            if let Some((tag, rest)) = text.split_once(": ") {
                if tag.len() > 1 && tag.len() < 30 && !tag.chars().any(|c| c.is_lowercase()) { text = rest }
            }
        }
        let (mut upper, mut letters) = (0, 0);
        for c in text.chars() { if c.is_alphabetic() { letters += 1; if c.is_uppercase() { upper += 1 } } }
        if letters == 0 || (letters > 3 && upper * 2 > letters) { return }
        if source == Source::Web && (text.len() < 20 || !text.ends_with(['.', '!', '?'])) { return }
        let mut parts = vec![];
        split_sentences(text, if self.german { ABBREVIATIONS_DE } else { ABBREVIATIONS_EN }, &mut parts);
        for p in parts {
            let Some(fixed) = self.rewrite(p) else { continue };
            let fixed = fixed.split_whitespace().collect::<Vec<_>>().join(" ");
            let (key, words) = key_of(&fixed);
            if words == 0 || words > 80 { continue }
            if source == Source::Web && (words < 3 || fixed.contains(['|', '=', '_', '\\', '^'])) { continue }
            out.push(Sentence { text: fixed, key, words });
        }
    }

    pub fn held_out(&self, s: &Sentence) -> bool {
        (s.words >= 3 && s.key % 500 == 0) || self.reserved.contains(&s.key)
    }
}

/// The value of `"text":"…"` in a line of JSON.
fn json_text(line: &str) -> Option<String> {
    let at = line.find("\"text\":")? + 7;
    let mut it = line[at..].trim_start().strip_prefix('"')?.chars();
    let mut out = String::with_capacity(line.len());
    let mut high = 0u32;
    while let Some(c) = it.next() {
        match c {
            '"' => return Some(out),
            '\\' => match it.next()? {
                'n' => out.push('\n'),
                't' | 'r' | 'b' | 'f' => out.push(' '),
                'u' => {
                    let mut v = 0;
                    for _ in 0..4 { v = v * 16 + it.next()?.to_digit(16)? }
                    match v {
                        0xD800..=0xDBFF => high = v,
                        0xDC00..=0xDFFF => out.extend(char::from_u32(0x10000 + ((high & 0x3FF) << 10) + (v & 0x3FF))),
                        _ => out.extend(char::from_u32(v)),
                    }
                }
                c => out.push(c),
            },
            c => out.push(c),
        }
    }
    None
}

/// Share of words only found in personal writing; separates forum posts from press releases.
fn chattiness(text: &str, german: bool) -> f32 {
    let marks: &[&str] = if german { &["ich", "du", "mir", "mich", "dir", "dich", "hab", "mal", "euch", "ihr", "wir", "ja"] }
        else { &["i", "you", "me", "my", "your", "i'm", "don't", "it's", "we", "so"] };
    let (mut hits, mut n) = (0, 0);
    for w in text.split_whitespace().take(3000) {
        n += 1;
        let w = w.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase();
        if marks.contains(&w.as_str()) { hits += 1 }
    }
    if n == 0 { 0.0 } else { hits as f32 / n as f32 }
}

pub fn files(lang: &str) -> Vec<(Source, std::path::PathBuf)> {
    let c = corpora();
    let mut v = vec![(Source::Subtitles, c.join(format!("{lang}_subs.txt.gz")))];
    v.push((Source::Tatoeba, c.join(if lang == "de" { "deu.tatoeba.tsv.bz2" } else { "eng.tatoeba.tsv.bz2" })));
    let mut web: Vec<_> = std::fs::read_dir(c.join("web")).map(|d| d.flatten().map(|e| e.path()).collect()).unwrap_or_default();
    web.retain(|p: &std::path::PathBuf| {
        let n = p.file_name().unwrap().to_string_lossy().to_string();
        n.contains(&format!("_{lang}_")) && (n.ends_with(".gz") || n.ends_with(".zst"))
    });
    web.sort();
    v.extend(web.into_iter().map(|p| (Source::Web, p)));
    v
}

/// Raw corpora → one clean sentence per line in `work/<lang>/{subs,tatoeba,chat,web}.txt`, with
/// the held-out part split off before anything is counted.
pub fn run(lang: &str) {
    let cleaner = Cleaner::new(lang);
    let dir = work(lang);
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::create_dir_all(corpora().join("bench")).unwrap();
    // Written beside the old files and renamed at the end, so an interrupted run leaves no half files.
    let names: Vec<String> = ["subs", "tatoeba", "chat", "web"].iter().flat_map(|n| [format!("{n}.txt"), format!("heldout.{n}.txt")]).collect();
    let part = |n: &String| dir.join(format!("{n}.part"));
    let mut out: Vec<_> = names.iter().step_by(2).map(|n| create(&part(n))).collect();
    let mut held: Vec<_> = names.iter().skip(1).step_by(2).map(|n| create(&part(n))).collect();
    let frozen = corpora().join(format!("bench/{lang}_heldout.txt"));
    let mut all_held = (!frozen.exists()).then(|| create(&frozen));
    let mut seen: Map<u64, u32> = Map::default();
    let mut kept = [0usize; 4];
    let mut total = 0usize;
    for (source, path) in files(lang) {
        if source == Source::Web && std::env::var("NO_WEB").is_ok() { continue }
        let started = std::time::Instant::now();
        par_blocks(open(&path), 4 << 20, *THREADS, |block| {
            let mut sentences: Vec<(usize, Sentence)> = vec![];
            let (mut scratch, mut local) = (String::new(), vec![]);
            match source {
                Source::Subtitles => {
                    // The corpus breaks sentences at subtitle borders; a lowercase start continues the line before.
                    let mut pending = String::new();
                    for line in block.lines() {
                        let line = line.trim();
                        let open = !pending.is_empty() && !pending.ends_with(['.', '!', '?', ':', '"', '…', '♪', ')', ']']);
                        if open && pending.len() < 300 && line.starts_with(|c: char| c.is_lowercase()) {
                            pending.push(' ');
                            pending.push_str(line);
                            continue;
                        }
                        cleaner.clean(&pending, source, &mut scratch, &mut local);
                        pending.clear();
                        pending.push_str(line);
                    }
                    cleaner.clean(&pending, source, &mut scratch, &mut local);
                    sentences.extend(local.into_iter().map(|s| (0, s)));
                }
                Source::Tatoeba => {
                    for line in block.lines() {
                        cleaner.clean(line.rsplit('\t').next().unwrap_or(""), source, &mut scratch, &mut local);
                    }
                    sentences.extend(local.into_iter().map(|s| (1, s)));
                }
                Source::Web => {
                    for line in block.lines() {
                        let Some(text) = json_text(line) else { continue };
                        let kind = if chattiness(&text, cleaner.german) > 0.045 { 2 } else { 3 };
                        for p in text.lines() { cleaner.clean(p, source, &mut scratch, &mut local) }
                        sentences.extend(local.drain(..).map(|s| (kind, s)));
                    }
                }
            }
            sentences
        }, |sentences| {
            for (kind, s) in sentences {
                total += 1;
                let n = seen.entry(s.key).or_insert(0);
                *n += 1;
                // The same film is in the corpus several times, but "Danke." is common for a reason.
                let keep = if s.words <= 4 { ((*n as f64).powf(0.75)).floor() > ((*n - 1) as f64).powf(0.75).floor() }
                    else { *n <= if s.words <= 6 { 3 } else { 1 } };
                if !keep { continue }
                if cleaner.held_out(&s) {
                    if *n == 1 {
                        writeln!(held[kind], "{}", s.text).unwrap();
                        if let Some(f) = &mut all_held { writeln!(f, "{}", s.text).unwrap() }
                    }
                    continue;
                }
                kept[kind] += 1;
                writeln!(out[kind], "{}", s.text).unwrap();
            }
        });
        println!("{}: {:.0} s, {total} sentences read, kept subs {} tatoeba {} chat {} web {}", path.display(), started.elapsed().as_secs_f32(), kept[0], kept[1], kept[2], kept[3]);
    }
    for w in out.iter_mut().chain(held.iter_mut()) { w.flush().unwrap() }
    drop((out, held));
    for n in &names { std::fs::rename(part(n), dir.join(n)).unwrap() }
}

pub fn show(lang: &str) {
    let cleaner = Cleaner::new(lang);
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).unwrap();
    let mut scratch = String::new();
    for l in input.lines() {
        let mut out = vec![];
        cleaner.clean(l, Source::Subtitles, &mut scratch, &mut out);
        println!("{l}\n    => {}", out.iter().map(|s| s.text.as_str()).collect::<Vec<_>>().join(" || "));
    }
}

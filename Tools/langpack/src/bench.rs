use crate::clean::key_of;
use crate::lexicon::*;
use crate::util::*;
use std::io::Write;

const AVOID: &[&str] = &[
    "tom", "mary", "maria", "john", "sir", "sire", "lord", "mylord", "majestät", "hoheit", "captain", "kapitän", "commander", "sergeant",
    "lieutenant", "agent", "detective", "general", "colonel", "major", "doktor", "doctor", "euer", "eure", "thou", "thee", "thy",
    "ma'am", "madam", "monsieur", "señor", "mister", "fräulein", "jesus", "gott", "god", "fuck", "fucking", "shit", "scheiße", "fick",
    "arschloch", "bitch", "nigger", "neger", "hure", "whore", "verdammt", "damn", "bastard", "mistkerl", "töten", "kill", "tot", "dead",
    "waffe", "gun", "blut", "blood", "leiche", "mord", "murder",
];

const PERSONAL: &[&str] = &[
    "ich", "du", "wir", "ihr", "mir", "mich", "dir", "dich", "uns", "euch", "mein", "dein", "unser", "meine", "deine", "hab", "bin", "bist",
    "i", "you", "we", "me", "my", "your", "us", "our", "i'm", "you're", "we're", "let's",
];

fn fits(text: &str, lex: &Lexicon) -> bool {
    let (_, words) = key_of(text);
    if !(3..=15).contains(&words) { return false }
    let Some(first) = text.chars().next() else { return false };
    if !first.is_uppercase() || !text.ends_with(['.', '!', '?']) || text.ends_with("..") || text.contains("?!") { return false }
    if !text.chars().all(|c| c.is_alphabetic() || " ,.!?'-".contains(c)) { return false }
    let body = text.trim_end_matches(['.', '!', '?']);
    if body.contains(['.', '!', '?']) || text.contains(" -") || text.contains("- ") || text.contains(",,") || text.contains(" ,") { return false }
    for (i, raw) in body.split(' ').enumerate() {
        let w = raw.trim_end_matches(',');
        if w.is_empty() || w.contains(',') || w.starts_with(['\'', '-']) || w.ends_with(['\'', '-']) { return false }
        let low = w.to_lowercase();
        if AVOID.contains(&low.as_str()) { return false }
        let e = lex.get(&low);
        let ok = if w == low { e.lower }
            else if w == capitalise(&low) { e.capital || (i == 0 && e.lower) || (low == "i" || low.starts_with("i'")) }
            else { lex.mixed.get(&low).is_some_and(|m| m == w) };
        if !ok || e.offensive { return false }
    }
    true
}

/// ~4,000 natural held-out sentences: mostly subtitles, then chat-like web text and Tatoeba.
pub fn run(lang: &str) {
    let path = corpora().join(format!("bench/{lang}_sentences.txt"));
    if path.exists() && std::env::var("FORCE").is_err() {
        println!("{} exists; it stays as it is (FORCE=1 rewrites it)", path.display());
        return;
    }
    let lex = Lexicon::load(lang);
    let dir = work(lang);
    let mut out = vec![];
    for (name, share) in [("subs", 2400), ("chat", 1000), ("tatoeba", 600)] {
        let text = read_text(&dir.join(format!("heldout.{name}.txt")));
        let mut seen = Set::default();
        let mut c: Vec<(u64, &str)> = text.lines().filter(|l| fits(l, &lex) && seen.insert(key_of(l).0)).map(|l| {
            let personal = l.split(|c: char| !c.is_alphabetic() && c != '\'').any(|w| PERSONAL.contains(&w.to_lowercase().as_str()));
            (stable_hash(l) / if personal { 1 } else { 3 }, l)
        }).collect();
        c.sort();
        println!("{name}: {} candidates", c.len());
        out.extend(c.into_iter().take(share).map(|x| x.1.to_string()));
    }
    out.sort_by_key(|l| stable_hash(&format!("order {l}")));
    write_atomic(&path, |w| for l in &out { writeln!(w, "{l}").unwrap() });
    println!("{}: {} sentences", path.display(), out.len());
}

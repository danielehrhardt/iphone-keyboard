mod bench;
mod clean;
mod compounds;
mod count;
mod eval;
mod lm;
mod spelling;
mod vocab;
mod lexicon;
mod util;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match args[..] {
        ["clean", lang] => clean::run(lang),
        ["clean-show", lang] => clean::show(lang),
        ["bench", lang] => bench::run(lang),
        ["stats", lang] => count::stats(lang),
        ["tokens", lang] => count::show_tokens(lang),
        ["vocab", lang] => vocab::build(lang),
        ["trim", lang] => vocab::trim(lang),
        ["modifiers", lang] => compounds::run(lang),
        ["ngrams", lang] => count::ngrams(lang),
        ["lm", lang] => lm::run(lang),
        ["eval", lang] => eval::run(lang),
        _ => {
            eprintln!("usage: langpack clean|clean-show <de|en>");
            std::process::exit(64);
        }
    }
}

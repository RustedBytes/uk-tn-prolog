//! Line-by-line CLI over stdin, same output formats as the SWI batch scripts
//! in tests/, so the two engines can be diffed.
//!
//! ```text
//! cargo run --release --example uk_tn -- [MODE] < input.txt
//!   default | tts_friendly | conservative | search_indexing   TN with a preset
//!   itn | itn_default | itn_tts                              inverse normalization
//!   flag                                                     uncertain spans
//!   tokens | sentences                                       byte-offset splits
//!   opt:k=v,...  flagopt:k=v,...    options, same spec as tests/batch_opt.pl
//! ```

use std::io::{self, BufRead, Write};
use uk_tn_prolog::{Engine, Options, Preset, Tn, UncertainSpan};

fn camel(s: &str) -> String {
    s.split('_')
        .map(|p| {
            let mut c = p.chars();
            c.next().map(|f| f.to_uppercase().chain(c).collect::<String>()).unwrap_or_default()
        })
        .collect()
}

fn flags(spans: &[UncertainSpan]) -> String {
    spans
        .iter()
        .map(|s| format!("{}:{}:{}:{}:{}", s.start, s.stop, camel(&s.category), camel(&s.severity), s.reason))
        .collect::<Vec<_>>()
        .join(" | ")
}

fn parse_options(body: &str) -> Options {
    let mut o = Options::default();
    for kv in body.split(',').filter(|s| !s.is_empty()) {
        let (k, v) = kv.split_once('=').expect("k=v");
        let b = Some(v == "true");
        let s = Some(v.to_string());
        match k {
            "preset" => {
                o.preset = match v {
                    "tts" => Preset::TtsFriendly,
                    "conservative" => Preset::Conservative,
                    "search" => Preset::SearchIndexing,
                    _ => Preset::Default,
                }
            }
            "range" => o.range_style = s,
            "phone" => o.phone_style = s,
            "date" => o.date_style = s,
            "colon" => o.colon_style = s,
            "order" => o.numeric_date_order = s,
            "currency" => o.currency_symbol_policy = s,
            "quote" => o.quote_style = s,
            "tolerance" => o.input_tolerance = s,
            "symbols" => o.symbol_style = s,
            "validate" => o.validate_dates = b,
            "thousands" => o.parse_thousand_separators = b,
            "network" => o.normalize_network_addresses = b,
            "homoglyphs" => o.repair_homoglyphs = b,
            "acronyms" => o.expand_known_acronyms = b,
            "spell" => o.spell_unknown_acronyms = b,
            "english" => o.normalize_english_words = b,
            "translit" => o.transliterate_latin = b,
            "asrvocab" => o.asr_vocabulary = v.split(';').map(String::from).collect(),
            "vocab" => {
                o.vocabulary = v
                    .split(';')
                    .filter_map(|p| p.split_once(':'))
                    .map(|(a, b)| (a.to_string(), b.to_string()))
                    .collect()
            }
            _ => panic!("unknown option {k}"),
        }
    }
    o
}

fn main() {
    // UK_TN_ENGINE=swi selects the SWI-Prolog backend (built with --features swi).
    match std::env::var("UK_TN_ENGINE").as_deref() {
        #[cfg(feature = "swi")]
        Ok("swi") => run::<uk_tn_prolog::SwiEngine>(),
        _ => run::<uk_tn_prolog::ScryerEngine>(),
    }
}

fn run<E: Engine>() {
    let mode = std::env::args().nth(1).unwrap_or_else(|| "default".into());
    let opts = mode.split_once(':').map(|(_, body)| parse_options(body));
    let mut tn = Tn::<E>::new();
    let mut out = io::stdout().lock();
    for line in io::stdin().lock().lines() {
        let line = line.expect("stdin");
        let result = match mode.as_str() {
            "itn" => tn.denormalize(&line),
            "itn_default" => tn.denormalize_preset(&line, Preset::Default),
            "itn_tts" => tn.denormalize_preset(&line, Preset::TtsFriendly),
            "asr" => tn.denormalize_asr(&line),
            "asr_drop" => tn.denormalize_asr_with(&line, true),
            "flag" => flags(&tn.flag_uncertain(&line)),
            m if m.starts_with("flagopt:") => flags(&tn.flag_uncertain_with(&line, opts.as_ref().unwrap())),
            m if m.starts_with("opt:") => tn.normalize_with(&line, opts.as_ref().unwrap()),
            "tokens" | "sentences" => {
                let subs = if mode == "tokens" { tn.tokenize(&line) } else { tn.split_sentences(&line) };
                subs.iter().map(|s| format!("{}:{}:{}", s.start, s.stop, s.text)).collect::<Vec<_>>().join(" | ")
            }
            preset => {
                let p = match preset {
                    "tts_friendly" => Preset::TtsFriendly,
                    "conservative" => Preset::Conservative,
                    "search_indexing" => Preset::SearchIndexing,
                    _ => Preset::Default,
                };
                tn.normalize_preset(&line, p)
            }
        };
        writeln!(out, "{result}").unwrap();
        out.flush().unwrap();
    }
}

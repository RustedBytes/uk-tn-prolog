//! Ukrainian text normalization (TN), inverse normalization (ITN), uncertainty
//! reporting, tokenization and sentence splitting, written in Prolog and run on
//! Scryer Prolog (pure Rust, no C dependencies).
//!
//! The `.pl` sources and the `ukrainian-tn` lexicons are compiled into the
//! binary with `include_str!`; the same files run unchanged on SWI-Prolog.
//!
//! ```no_run
//! use uk_tn_prolog::{Normalizer, Preset};
//! let mut tn = Normalizer::new();
//! assert_eq!(tn.normalize("5 кг"), "п'ять кілограмів");
//! assert_eq!(tn.normalize_preset("5–7 кг", Preset::TtsFriendly), "від п'яти до семи кілограмів");
//! assert_eq!(tn.denormalize("п'ять кілограмів"), "5 кг");
//! assert_eq!(tn.denormalize("о пів на третю"), "о 2:30");
//! assert_eq!(tn.denormalize_asr("я заплатив тисячу двісті гривень"), "я заплатив 1200 грн");
//! ```

use scryer_prolog::{LeafAnswer, Machine, MachineBuilder, Term};

#[cfg(feature = "python")]
mod python;
mod pool;
pub use pool::{NormalizerPool, Pool};
pub use ScryerEngine as DefaultEngine;
#[cfg(feature = "swi")]
mod swi;
#[cfg(feature = "swi")]
pub use swi::{SwiEngine, SwiNormalizer, SwiPool};


/// Prolog sources, in load order. Each file's SWI-only header is dropped.
const SOURCES: &[(&str, &str)] = &[
    ("lib/chars.pl", include_str!("../../lib/chars.pl")),
    ("lib/regex.pl", include_str!("../../lib/regex.pl")),
    ("lib/numbers.pl", include_str!("../../lib/numbers.pl")),
    ("lib/util.pl", include_str!("../../lib/util.pl")),
    ("lib/lexicon.pl", include_str!("../../lib/lexicon.pl")),
    ("lib/patterns.pl", include_str!("../../lib/patterns.pl")),
    ("lib/readers.pl", include_str!("../../lib/readers.pl")),
    ("passes/structural.pl", include_str!("../../passes/structural.pl")),
    ("passes/abbreviations.pl", include_str!("../../passes/abbreviations.pl")),
    ("passes/context.pl", include_str!("../../passes/context.pl")),
    ("passes/ordinals.pl", include_str!("../../passes/ordinals.pl")),
    ("passes/protect.pl", include_str!("../../passes/protect.pl")),
    ("passes/units.pl", include_str!("../../passes/units.pl")),
    ("passes/currency.pl", include_str!("../../passes/currency.pl")),
    ("passes/dates.pl", include_str!("../../passes/dates.pl")),
    ("passes/ranges.pl", include_str!("../../passes/ranges.pl")),
    ("passes/identifiers.pl", include_str!("../../passes/identifiers.pl")),
    ("passes/asr.pl", include_str!("../../passes/asr.pl")),
    ("passes/alphanumeric.pl", include_str!("../../passes/alphanumeric.pl")),
    ("passes/uncertainty.pl", include_str!("../../passes/uncertainty.pl")),
    ("passes/rozpodil.pl", include_str!("../../passes/rozpodil.pl")),
    ("pipeline.pl", include_str!("../../pipeline.pl")),
    ("tn_core.pl", include_str!("../../tn_core.pl")),
    ("itn.pl", include_str!("../../itn.pl")),
];

/// Lexicons: file contents, functor, column kinds (`a` atom, `c` char list).
/// Mirrors `lexicon_spec/4` in lib/lexicon.pl.
/// The lexicon files by name, for engines that read them from disk (SWI).
#[cfg(feature = "swi")]
const LEXICON_FILES: &[(&str, &str)] = &[
    ("data/units.tsv", include_str!("../../data/units.tsv")),
    ("data/counted_nouns.tsv", include_str!("../../data/counted_nouns.tsv")),
    ("data/abbreviations.tsv", include_str!("../../data/abbreviations.tsv")),
    ("data/acronyms.tsv", include_str!("../../data/acronyms.tsv")),
    ("data/brands.tsv", include_str!("../../data/brands.tsv")),
    ("data/english_words.tsv", include_str!("../../data/english_words.tsv")),
    ("data/counted_oblique.tsv", include_str!("../../data/counted_oblique.tsv")),
    ("data/currencies.tsv", include_str!("../../data/currencies.tsv")),
    ("data/finance_units.tsv", include_str!("../../data/finance_units.tsv")),
];

const LEXICONS: &[(&str, &str, &str, &str)] = &[
    (include_str!("../../data/units.tsv"), "unit", "acccca", "key"),
    (include_str!("../../data/counted_nouns.tsv"), "noun", "accca", "key"),
    (include_str!("../../data/abbreviations.tsv"), "abbreviation", "cc", "key"),
    (include_str!("../../data/acronyms.tsv"), "acronym", "cc", "acronym"),
    (include_str!("../../data/brands.tsv"), "brand", "cc", "latin"),
    (include_str!("../../data/english_words.tsv"), "english_word", "cc", "latin"),
    (include_str!("../../data/counted_oblique.tsv"), "counted_oblique", "ca", "key"),
    (include_str!("../../data/currencies.tsv"), "currency", "acccccacccaaa", "code"),
    (include_str!("../../data/finance_units.tsv"), "finance_unit", "acccca", "code"),
];

/// Library imports and the few list predicates Scryer does not ship.
const SCRYER_PRELUDE: &str = r#"
:- use_module(library(dcgs)).
:- use_module(library(lists)).
:- use_module(library(dif)).
:- use_module(library(between)).
:- use_module(library(iso_ext)).

last([X], X) :- !.
last([_|T], X) :- last(T, X).
include(_, [], []).
include(P, [X|Xs], Out) :- ( call(P, X) -> Out = [X|Out1] ; Out = Out1 ), include(P, Xs, Out1).
exclude(_, [], []).
exclude(P, [X|Xs], Out) :- ( call(P, X) -> Out = Out1 ; Out = [X|Out1] ), exclude(P, Xs, Out1).
msort(L, S) :- msort_keys(L, K), keysort(K, KS), msort_vals(KS, S).
msort_keys([], []).
msort_keys([X|Xs], [X-x|Ks]) :- msort_keys(Xs, Ks).
msort_vals([], []).
msort_vals([X-_|Ks], [X|Xs]) :- msort_vals(Ks, Xs).
max_list([X|Xs], M) :- foldl(max_list_, Xs, X, M).
max_list_(X, A, M) :- M is max(X, A).
min_list([X|Xs], M) :- foldl(min_list_, Xs, X, M).
min_list_(X, A, M) :- M is min(X, A).
atom_number(A, N) :- atom_chars(A, Cs), catch(number_chars(N, Cs), _, fail).
is_list(L) :- nonvar(L), ( L == [] -> true ; L = [_|T], is_list(T) ).
:- dynamic(kv_/2).
kv_put(K, V) :- assertz(kv_(K, V)).
kv_get(K, V) :- kv_(K, V0), !, V = V0.
:- dynamic(counter_/2).
next_counter(K, N) :- ( retract(counter_(K, N0)) -> true ; N0 = 0 ), N is N0 + 1, assertz(counter_(K, N)).
"#;

/// The crate's normalization presets.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Preset {
    #[default]
    Default,
    TtsFriendly,
    Conservative,
    SearchIndexing,
}

impl Preset {
    fn atom(self) -> &'static str {
        match self {
            Preset::Default => "default",
            Preset::TtsFriendly => "tts_friendly",
            Preset::Conservative => "conservative",
            Preset::SearchIndexing => "search_indexing",
        }
    }
}

/// Normalization options, as in the crate's `NormalizeOptions`. Every field is
/// optional: `None` keeps the default (or the preset's value). Enum-valued
/// options take the snake_case variant name, e.g. `Some("from_to".into())`.
#[derive(Clone, Debug, Default)]
pub struct Options {
    pub preset: Preset,
    pub expand_known_acronyms: Option<bool>,
    pub spell_unknown_acronyms: Option<bool>,
    pub normalize_english_words: Option<bool>,
    pub transliterate_latin: Option<bool>,
    pub repair_homoglyphs: Option<bool>,
    pub validate_dates: Option<bool>,
    pub parse_thousand_separators: Option<bool>,
    pub normalize_network_addresses: Option<bool>,
    /// keep | guillemets | straight | strip
    pub quote_style: Option<String>,
    /// compact | from_to
    pub range_style: Option<String>,
    /// grouped | digit_by_digit
    pub phone_style: Option<String>,
    /// expand | preserve
    pub symbol_style: Option<String>,
    /// formal | spoken
    pub date_style: Option<String>,
    /// contextual | clock | ratio
    pub colon_style: Option<String>,
    /// day_month_year | month_day_year | preserve_ambiguous
    pub numeric_date_order: Option<String>,
    /// assume_common | preserve_ambiguous
    pub currency_symbol_policy: Option<String>,
    /// strict | asr
    pub input_tolerance: Option<String>,
    /// Canonical words to repair ASR-distorted tokens against.
    pub asr_vocabulary: Vec<String>,
    /// Latin word -> Cyrillic reading, checked before the built-in lexicons.
    pub vocabulary: Vec<(String, String)>,
}

impl Options {
    /// The options as a Prolog list: explicit values first, then the preset's.
    fn to_prolog(&self) -> String {
        let mut items: Vec<String> = Vec::new();
        let flags = [
            ("expand_known_acronyms", self.expand_known_acronyms),
            ("spell_unknown_acronyms", self.spell_unknown_acronyms),
            ("normalize_english_words", self.normalize_english_words),
            ("transliterate_latin", self.transliterate_latin),
            ("repair_homoglyphs", self.repair_homoglyphs),
            ("validate_dates", self.validate_dates),
            ("parse_thousand_separators", self.parse_thousand_separators),
            ("normalize_network_addresses", self.normalize_network_addresses),
        ];
        for (k, v) in flags {
            if let Some(v) = v {
                items.push(format!("{k}={v}"));
            }
        }
        let enums = [
            ("quote_style", &self.quote_style),
            ("range_style", &self.range_style),
            ("phone_style", &self.phone_style),
            ("symbol_style", &self.symbol_style),
            ("date_style", &self.date_style),
            ("colon_style", &self.colon_style),
            ("numeric_date_order", &self.numeric_date_order),
            ("currency_symbol_policy", &self.currency_symbol_policy),
            ("input_tolerance", &self.input_tolerance),
        ];
        for (k, v) in enums {
            if let Some(v) = v.as_deref() {
                assert!(
                    !v.is_empty() && v.chars().all(|c| c.is_ascii_lowercase() || c == '_'),
                    "invalid value for {k}: {v:?}"
                );
                items.push(format!("{k}={v}"));
            }
        }
        if !self.asr_vocabulary.is_empty() {
            let words: Vec<String> = self.asr_vocabulary.iter().map(|w| string(w)).collect();
            items.push(format!("asr_vocabulary=[{}]", words.join(",")));
        }
        if !self.vocabulary.is_empty() {
            let pairs: Vec<String> = self
                .vocabulary
                .iter()
                .map(|(k, v)| format!("{}-{}", string(&k.to_lowercase()), string(v)))
                .collect();
            items.push(format!("vocabulary=[{}]", pairs.join(",")));
        }
        format!("[{}]", items.join(","))
    }
}

/// A byte span of the input, as the crate's `Substring`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Substring {
    pub start: usize,
    pub stop: usize,
    pub text: String,
}

/// A place where normalization involved a judgement call (the crate's
/// `UncertainSpan`). `category` and `severity` are snake_case names such as
/// `ambiguous_number_grouping` and `warning`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct UncertainSpan {
    pub start: usize,
    pub stop: usize,
    pub text: String,
    pub reason: String,
    pub category: String,
    pub severity: String,
}

/// A Prolog engine with the program loaded: runs a goal text that binds
/// `Out` and returns it as text, spans or substrings. [`ScryerEngine`] is
/// the default; [`SwiEngine`] (feature `swi`) embeds SWI-Prolog.
pub trait Engine {
    /// Loads the program (once per engine; an engine stays on its thread).
    fn load() -> Self
    where
        Self: Sized;
    /// `Out` as text (a char list), or `None` if the goal failed.
    fn text(&mut self, goal: &str) -> Option<String>;
    /// `Out` as a list of `span/6` terms.
    fn spans(&mut self, goal: &str) -> Vec<UncertainSpan>;
    /// `Out` as a list of `sub/3` terms.
    fn subs(&mut self, goal: &str) -> Vec<Substring>;
}

/// The normalizer API over any [`Engine`].
///
/// Loading compiles a few thousand clauses, so build one and reuse it. It is
/// not `Send`; keep one per thread, or use a [`Pool`] for batches.
pub struct Tn<E: Engine> {
    engine: E,
}

/// The normalizer on Scryer Prolog (pure Rust).
pub type Normalizer = Tn<ScryerEngine>;

impl<E: Engine> Default for Tn<E> {
    fn default() -> Self {
        Self::new()
    }
}

impl<E: Engine> Tn<E> {
    /// Loads the program and the lexicons.
    pub fn new() -> Self {
        Self { engine: E::load() }
    }

    /// Text -> spoken words with the crate's default options.
    pub fn normalize(&mut self, text: &str) -> String {
        self.normalize_with(text, &Options::default())
    }

    /// Text -> spoken words with a preset.
    pub fn normalize_preset(&mut self, text: &str, preset: Preset) -> String {
        self.normalize_with(text, &Options { preset, ..Options::default() })
    }

    /// Text -> spoken words with explicit options.
    pub fn normalize_with(&mut self, text: &str, options: &Options) -> String {
        let query = format!(
            "preset_options({}, P), append({}, P, O), tn_normalize(O, {}, Out).",
            options.preset.atom(),
            options.to_prolog(),
            string(text)
        );
        self.engine.text(&query).unwrap_or_else(|| text.to_owned())
    }

    /// Spoken words -> text (inverse normalization). Every conversion is
    /// checked: normalizing the result with the default or the tts_friendly
    /// preset gives the input back.
    pub fn denormalize(&mut self, text: &str) -> String {
        let query = format!("itn_chars({}, Out).", string(text));
        self.engine.text(&query).unwrap_or_else(|| text.to_owned())
    }

    /// Inverse normalization checked against one preset only.
    pub fn denormalize_preset(&mut self, text: &str, preset: Preset) -> String {
        let query = format!("itn_chars([{}], {}, Out).", preset.atom(), string(text));
        self.engine.text(&query).unwrap_or_else(|| text.to_owned())
    }

    /// Inverse normalization for speech recognizer output: lowercase text
    /// without punctuation, missing apostrophes, colloquial numbers ("пів на
    /// третю", "півтора кілограма", "о дев'ятій тридцять"), phone digit runs.
    pub fn denormalize_asr(&mut self, text: &str) -> String {
        self.denormalize_asr_with(text, false)
    }

    /// [`denormalize_asr`](Self::denormalize_asr); with `drop_fillers`,
    /// hesitations ("е-е", "ммм") are removed.
    pub fn denormalize_asr_with(&mut self, text: &str, drop_fillers: bool) -> String {
        let opts = if drop_fillers { "[fillers(drop)]" } else { "[]" };
        let query = format!("itn_asr_chars({}, {}, Out).", opts, string(text));
        self.engine.text(&query).unwrap_or_else(|| text.to_owned())
    }

    /// The crate's `flag_uncertain`: every judgement call, with byte offsets.
    pub fn flag_uncertain(&mut self, text: &str) -> Vec<UncertainSpan> {
        self.engine.spans(&format!("flag_uncertain(none, {}, Out).", string(text)))
    }

    /// The crate's `flag_uncertain_with`: warnings the options resolve are omitted.
    pub fn flag_uncertain_with(&mut self, text: &str, options: &Options) -> Vec<UncertainSpan> {
        self.engine.spans(&format!(
            "preset_options({}, P), append({}, P, O), flag_uncertain(O, {}, Out).",
            options.preset.atom(),
            options.to_prolog(),
            string(text)
        ))
    }

    /// Splits text into tokens, with byte offsets.
    pub fn tokenize(&mut self, text: &str) -> Vec<Substring> {
        self.engine.subs(&format!("tokenize({}, Out).", string(text)))
    }

    /// Splits text into sentences, with byte offsets.
    pub fn split_sentences(&mut self, text: &str) -> Vec<Substring> {
        self.engine.subs(&format!("split_sentences({}, Out).", string(text)))
    }
}

/// Scryer Prolog, embedded: no C dependencies.
pub struct ScryerEngine {
    machine: Machine,
}

impl Engine for ScryerEngine {
    fn load() -> Self {
        let mut machine = MachineBuilder::default().build();
        machine.consult_module_string("uk_tn", program());
        // A load error surfaces as an exception on the first query.
        let loaded = machine.run_query("true.").collect::<Vec<_>>().into_iter().next();
        assert!(
            matches!(loaded, Some(Ok(LeafAnswer::True))),
            "uk-tn-prolog: the Prolog program did not load: {loaded:?}"
        );
        Self { machine }
    }

    fn text(&mut self, goal: &str) -> Option<String> {
        self.first_out(goal).and_then(|t| term_text(&t))
    }

    fn subs(&mut self, goal: &str) -> Vec<Substring> {
        let Some(Term::List(items)) = self.first_out(goal) else { return Vec::new() };
        items
            .iter()
            .filter_map(|t| match t {
                Term::Compound(f, args) if f == "sub" && args.len() == 3 => Some(Substring {
                    start: term_usize(&args[0])?,
                    stop: term_usize(&args[1])?,
                    text: term_text(&args[2])?,
                }),
                _ => None,
            })
            .collect()
    }

    fn spans(&mut self, goal: &str) -> Vec<UncertainSpan> {
        let Some(Term::List(items)) = self.first_out(goal) else { return Vec::new() };
        items
            .iter()
            .filter_map(|t| match t {
                Term::Compound(f, a) if f == "span" && a.len() == 6 => Some(UncertainSpan {
                    start: term_usize(&a[0])?,
                    stop: term_usize(&a[1])?,
                    text: term_text(&a[2])?,
                    reason: term_text(&a[3])?,
                    category: term_atom(&a[4])?,
                    severity: term_atom(&a[5])?,
                }),
                _ => None,
            })
            .collect()
    }
}

impl ScryerEngine {
    fn first_out(&mut self, query: &str) -> Option<Term> {
        // Errors become failure inside Prolog, and the query is made
        // deterministic and run to completion: Scryer 0.10 can crash when a
        // query is abandoned with choice points left, or ends in an exception.
        let goal = query.trim_end().trim_end_matches('.');
        let query = format!("catch(once(({goal})), _, fail).");
        let mut answers = self.machine.run_query(query);
        let answer = answers.next()?;
        answers.for_each(drop);
        match answer {
            Ok(LeafAnswer::LeafAnswer { bindings, .. }) => bindings.get("Out").cloned(),
            _ => None,
        }
    }
}

fn term_text(t: &Term) -> Option<String> {
    match t {
        Term::String(s) => Some(s.clone()),
        Term::List(items) if items.is_empty() => Some(String::new()),
        Term::Atom(a) if a == "[]" => Some(String::new()),
        // A char list Scryer did not fold into a string (e.g. with a NUL inside).
        Term::List(items) => items
            .iter()
            .map(|i| match i {
                Term::Atom(a) if a.chars().count() == 1 => a.chars().next(),
                _ => None,
            })
            .collect(),
        _ => None,
    }
}

fn term_atom(t: &Term) -> Option<String> {
    match t {
        Term::Atom(a) => Some(a.clone()),
        _ => None,
    }
}

fn term_usize(t: &Term) -> Option<usize> {
    match t {
        Term::Integer(i) => i.to_string().parse().ok(),
        _ => None,
    }
}

/// The whole program: prelude, sources without their SWI headers, lexicon facts.
#[doc(hidden)]
pub fn program() -> String {
    let mut p = String::from(SCRYER_PRELUDE);
    for (_, src) in SOURCES {
        p.push_str(&strip_swi_header(src));
        p.push('\n');
    }
    for (tsv, functor, kinds, header) in LEXICONS {
        for fields in tsv_rows(tsv) {
            if fields.len() != kinds.len() || fields[0] == *header {
                continue;
            }
            let args: Vec<String> = fields
                .iter()
                .zip(kinds.chars())
                .map(|(f, k)| if k == 'a' { atom(f) } else { string(f) })
                .collect();
            p.push_str(&format!("{functor}({}).\n", args.join(", ")));
        }
    }
    // unit_ix(FormAtom, Column, Key, Gender), as build_index/0 makes it in SWI.
    let (units, _, kinds, header) = LEXICONS[0];
    for f in tsv_rows(units) {
        if f.len() != kinds.len() || f[0] == header {
            continue;
        }
        for (col, form) in [("one", f[1]), ("few", f[2]), ("many", f[3]), ("gen_sg", f[4])] {
            p.push_str(&format!("unit_ix({}, {col}, {}, {}).\n", atom(form), atom(f[0]), atom(f[5])));
        }
    }
    p
}

/// Drops every block between `%% BEGIN SWI HEADER` and `%% END SWI HEADER`.
fn strip_swi_header(src: &str) -> String {
    let mut out = String::with_capacity(src.len());
    let mut skipping = false;
    for line in src.lines() {
        if line.starts_with("%% BEGIN SWI HEADER") {
            skipping = true;
        } else if line.starts_with("%% END SWI HEADER") {
            skipping = false;
        } else if !skipping {
            out.push_str(line);
            out.push('\n');
        }
    }
    out
}

/// Data rows: comments and blank lines are skipped (the header by the caller).
fn tsv_rows(tsv: &str) -> impl Iterator<Item = Vec<&str>> {
    tsv.lines()
        .map(|l| l.trim_end_matches('\r'))
        .filter(|l| !l.is_empty() && !l.starts_with('#'))
        .map(|l| l.split('\t').collect())
}

fn atom(s: &str) -> String {
    format!("'{}'", s.replace('\\', "\\\\").replace('\'', "\\'"))
}

fn string(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' => out.push_str("\\n"),
            '\t' => out.push_str("\\t"),
            '\r' => out.push_str("\\r"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\x{:x}\\", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn header_blocks_are_removed() {
        let src = "%% BEGIN SWI HEADER\n:- module(x, []).\n%% END SWI HEADER\nfoo.\n";
        assert_eq!(strip_swi_header(src), "foo.\n");
    }

    #[test]
    fn strings_are_escaped() {
        assert_eq!(string(r#"a"b\c"#), r#""a\"b\\c""#);
        assert_eq!(atom("п'ять"), r"'п\'ять'");
    }

    #[test]
    fn options_render_as_a_prolog_list() {
        let o = Options {
            range_style: Some("from_to".into()),
            vocabulary: vec![("Google".into(), "гуголь".into())],
            ..Options::default()
        };
        assert_eq!(o.to_prolog(), r#"[range_style=from_to,vocabulary=["google"-"гуголь"]]"#);
    }
}

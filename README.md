# uk-tn-prolog

Ukrainian text normalization written in Prolog: a port of
[RustedBytes/ukrainian-tn](https://github.com/RustedBytes/ukrainian-tn) that
gives the same output as the crate, plus inverse normalization (ITN) that the
crate does not have: spoken Ukrainian back to written text, checked by the
TN pipeline itself.

- **Same output as the crate.** TN, all four presets, every option,
  `flag_uncertain`, the tokenizer and the sentence splitter are checked line by
  line against the crate itself (see *Test results*).
- **ITN that TN confirms.** Every conversion ITN makes is normalized again;
  it is kept only if TN reads it back as the same words. On the spoken form of
  2,857 test sentences, TN reads every ITN output back word for word.
- **One source, two engines.** The same `.pl` files run on SWI-Prolog
  (development, tests) and on [Scryer Prolog](https://github.com/mthom/scryer-prolog)
  embedded in a Rust crate (`rust/`, pure Rust, no C dependencies), which also
  builds a Python package. The crate can embed SWI-Prolog instead (feature
  `swi`), about 3× faster.
- **Batches in parallel**: thread pools in Rust and Python, and
  `normalize_batch/3` in SWI.

```console
$ swipl
?- [tn].
?- normalize("Зустріч о 14:30, ціна $1,234.56, 5–7 кг.", S).
S = "Зустріч о чотирнадцятій годині тридцять хвилин, ціна тисяча двісті тридцять чотири долари п'ятдесят шість центів, п'ять сім кілограмів.".
?- normalize_preset(tts_friendly, "5–7 кг", S).
S = "від п'яти до семи кілограмів".
?- normalize_with([colon_style=ratio, vocabulary=["Google"-"гугл"]], "Google 3:1", S).
S = "гугл три до одного".
?- denormalize("мінус п'ять градусів Цельсія", S).
S = "−5 °C".
?- flag_uncertain("12.03.2024", Spans).
Spans = [span(0, 10, "12.03.2024", "ambiguous numeric date order (day/month or month/day)", date, warning)].
```

```rust
use uk_tn_prolog::{Normalizer, Options, Preset};
let mut tn = Normalizer::new();
tn.normalize("5 кг");                                     // "п'ять кілограмів"
tn.normalize_preset("5–7 кг", Preset::TtsFriendly);       // "від п'яти до семи кілограмів"
tn.normalize_with("14:30", &Options { colon_style: Some("ratio".into()), ..Default::default() });
tn.denormalize("п'ять кілограмів");                       // "5 кг"
tn.flag_uncertain("12.03.2024");                          // Vec<UncertainSpan>, byte offsets
tn.tokenize("Ціна 1 км.");  tn.split_sentences("Привіт. Як справи?");

// Batches on a pool of threads, one Prolog engine each, results in order:
let pool = uk_tn_prolog::NormalizerPool::new(8);
let spoken = pool.normalize_batch(&lines, &Options::default());
let written = pool.denormalize_batch(&spoken);

// With `--features swi` (links libswipl): the same API on SWI-Prolog.
let mut fast = uk_tn_prolog::SwiNormalizer::new();
let pool = uk_tn_prolog::SwiPool::new(8);
```

```python
import uk_tn_prolog as tn          # cd rust && maturin build --release
n = tn.Normalizer()
n.normalize("5–7 кг", preset="tts_friendly")
n.normalize("автентифікацея", input_tolerance="asr", asr_vocabulary=["автентифікація"])
n.flag_uncertain("12.03.2024", numeric_date_order="day_month_year")   # []

pool = tn.Pool()                   # one thread per CPU; the GIL is released
pool.normalize_batch(lines, preset="tts_friendly")
pool.denormalize_batch(spoken)
# Wheels built with --features python,swi also take engine="swi":
tn.Normalizer(engine="swi"); tn.Pool(8, engine="swi")
```

```console
?- normalize_batch([], ["5 кг", "14:30"], Outs).        % SWI: concurrent_maplist
```

## ASR mode (speech recognizer output)

`denormalize_asr` is ITN tuned for raw transcripts: lowercase, no
punctuation, recognizer spelling noise, colloquial numbers.

```prolog
?- denormalize_asr("я заплатив тисячу двісті гривень за квиток", T).
T = "я заплатив 1200 грн за квиток".
?- denormalize_asr([fillers(drop)], "ну е-е десь пятсот метрів", T).
T = "ну десь 500 м".
```

```rust
tn.denormalize_asr("приходь о девятій тридцять");             // "приходь о 9:30"
tn.denormalize_asr_with("ммм двадцять хвилин", true);          // "20 хвилин"
pool.denormalize_asr_batch(&texts, false);
```

```python
n.denormalize_asr("купи півтора кілограма яблук")              # 'купи 1,5 кг яблук'
pool.denormalize_asr_batch(texts, drop_fillers=True)
```

What it adds over `denormalize`:

| Spoken | Written |
|---|---|
| тисячу двісті гривень, одну тисячу штук (accusative) | 1200 грн, 1000 штук |
| пятсот, девяносто, дев’ять (missing / curly apostrophe) | 500, 90, 9 |
| о дев'ятій тридцять, о двадцять першій нуль нуль, о десятій | о 9:30, о 21:00, о 10:00 |
| о шостій ранку, о першій годині ночі | о 6:00 ранку, о 1:00 ночі |
| пів на третю, за чверть п'ята | 2:30, 4:45 |
| півтора кілограма, півтори тисячі гривень, пів кілограма | 1,5 кг, 1500 грн, 0,5 кг |
| два з половиною кілометри, три з половиною тисячі гривень | 2,5 км, 3500 грн |
| три цілих п'ять десятих відсотка (no "і") | 3,5% |
| тридцять шість і шість градусів, мінус п'ять градусів | 36,6°, −5° |
| нуль дев'ять сім один два ..., нуль шістдесят сім сто двадцять три ... | 0971234567, 0671234567 |
| 5 тисяч гривень (digits mixed in) | 5000 грн |
| плюс двадцять три | +23 |
| першого вересня тисяча дев'ятсот сімдесят сьомого року | 1 вересня 1977 року |

Kept as words: time units after a number ("40 хвилин", "2 години 30 хвилин";
a clock "H:MM" only after a preposition), "одну хвилину", "один з нас",
"двоє дітей", "мільйон людей", "четверта година", "сьома година ранку",
"пів години". Fillers (е, е-е, м, ммм, гм, ...) are kept unless
`fillers(drop)` is given.

How: the ASR mode adds its own proposals (clock times, colloquial and
digit quantities, phone runs, dates written with the month name), which are
taken as they are; every other proposal must pass the TN read-back check,
either exactly or leniently (word endings, apostrophes, "і"/"та", number
words compared by value), since recognizer text rarely matches TN's output
word for word. Outside ASR mode nothing changes.

Gold set: `tests/asr/gold.tsv` (85 utterances, each also tried with curly
apostrophes, without apostrophes and capitalised: 232 checks). Add your
own transcripts there: `spoken<TAB>expected[<TAB>drop]`.

Speed: about 25 ms per utterance on SWI-Prolog, 90 ms on Scryer (one
thread; the pools scale with cores).

## What it covers

Everything the crate's `normalize_with` does, in the crate's pass order:

- **Numbers:** cardinals to 10¹⁸ in every case and gender, ordinals (`2-й`,
  `5-го`, Roman centuries), decimals, fractions, signs, thousand separators and
  their ambiguity rules, compound words (`2087-ий`).
- **Measurements:** 236 units, counted nouns re-inflected to agree, case after
  prepositions, ranges (compact or *від…до*), temperature, percent and `‰`.
- **Money:** every ISO 4217 currency (symbols, codes, word forms, minor units),
  finance units (`млн грн`, `bps`), the ambiguous-symbol policy.
- **Dates and time:** numeric dates in three orders with validation, spelled
  months, day ranges, formal and spoken styles, clock times after о/з/до,
  ratio vs clock for `a:b`.
- **Text:** abbreviations, acronyms (expand known, spell unknown), brands,
  English words, Latin transliteration, homoglyph repair, typography and quote
  styles, symbols.
- **Structured text:** phone numbers (grouped or digit by digit), URLs, e-mail,
  IP addresses, ISBNs, UUIDs and other identifiers, addresses, section numbers,
  MediaWiki headings.
- **ASR tolerance:** a user vocabulary matched exactly, by canonical key or by
  Damerau–Levenshtein distance; repair of split multi-word terms.
- **`flag_uncertain`**: every judgement call with its byte span, category and
  severity; options that settle a call remove its warning.
- **`rozpodil`**: tokenizer and sentence splitter with byte offsets.
- **ITN** (not in the crate), `denormalize/2`: everything above that TN
  writes out in words comes back as written text, in any case and gender:
  *з шістдесятьма тестами* → `з 60 тестами`, *у тисяча дев'ятсот дев'яносто
  першому році* → `у 1991 році`, *сто двадцять гривень* → `120 грн`,
  *десять цілих і п'ять десятих секунди* → `10,5 с`, *першого вересня тисяча
  дев'ятсот сімдесят сьомого року* → `01.09.1977`, *вісім плюс дев'ять
  дорівнює дванадцять* → `8 + 9 = 12`, *справа номер вісімсот сорок дев'ять
  слеш …* → `справа № 849/1796/16`, *плюс три вісім нуль …* →
  `+380904036912`, *товариство з обмеженою відповідальністю* → `ТОВ`,
  *пайтон три крапка вісім* → `Python 3.8`, *п'ятнадцятирічний* →
  `15-річний`, *мінус сім градусів Цельсія* → `−7 °C`, coordinates, IP
  addresses, UTC offsets, card and passport numbers, number plates, and the
  colloquial *пів на третю* → `2:30`. A lone number word below ten («один з
  нас», «п'ятеро») stays a word.

  How it works (`itn.pl`): grammars propose written forms for every place in
  the sentence, generously (all cases, several spellings: `$12` and
  `12 USD`, `−7` and `-7`, `01.09.1977` and `1 вересня 1977 року`). A
  proposal is accepted only if TN, with the default or the tts_friendly
  preset, turns it back into the words it replaces, first on its own and then
  in the whole sentence. So the TN rules decide which reading is right, and
  ITN does not write something that TN would read differently. Two
  exceptions: colloquial clock times (*пів на третю*), which TN never says, and
  sentences that TN itself would change (then each conversion is checked
  where it stands).

## Layout

| Path | What |
|---|---|
| `tn.pl` | SWI front end: `normalize/2`, `normalize_preset/3`, `normalize_with/3`, `denormalize/2`, `denormalize_preset/3`, `flag_uncertain/2,3`; loads `data/` |
| `itn.pl` | ITN: proposal grammars, checking against TN, the sentence-level search |
| `pipeline.pl` | The pass order of the crate's `normalize_with`, presets, option resolution |
| `passes/` | One file per stage: structural, abbreviations, context, ordinals, protect, units, currency, dates, ranges, identifiers, alphanumeric, asr, uncertainty, rozpodil |
| `lib/` | `regex.pl` (a backtracking regex engine with the crate's semantics), `numbers.pl` (reversible number grammar), `readers.pl`, `patterns.pl`, `lexicon.pl`, `chars.pl`, `util.pl` |
| `tn_core.pl` | The first prototype's reversible grammar (`written//1`, `spoken//1`); ITN uses it as one of its proposal sources |
| `data/` | The crate's nine lexicons, unchanged |
| `rust/` | Rust crate: `Normalizer` (Scryer), `SwiNormalizer` (`--features swi`), `NormalizerPool`/`SwiPool`, `Options`, `Preset`; Python bindings (`--features python`, `maturin`) |
| `tests/` | goldens, differential scripts against the crate, SWI vs Scryer parity, plunit |

How the sharing works: each `.pl` file has an SWI-only block between
`%% BEGIN SWI HEADER` and `%% END SWI HEADER` (module declaration, flags). The
Rust loader drops those blocks, adds Scryer's libraries and the few list
predicates Scryer lacks (`last/2`, `include/3`, `msort/2`…), and appends the
lexicons as facts. Scryer loads all files into one namespace, so predicate
names are unique across files.

## Running the tests

```console
swipl -g run_tests -t halt tests/unit.pl                  # 46 plunit tests
swipl tests/golden.pl                                     # the crate's golden files
swipl tests/itn_roundtrip.pl                              # ITN(TN(x)) == x
swipl tests/itn_eval.pl tts_friendly < spoken.txt         # ITN on spoken text: read-back, words left
swipl tests/asr_eval.pl                                   # ASR gold set (tests/asr/gold.tsv)
swipl tests/batch_asr.pl [drop] < transcripts.txt         # ASR ITN, one line per line
python3 tests/corpus_gen.py 2000 7 > gen.txt              # random corpus mixing every feature
python3 tests/crate_diff.py gen.txt default tts_friendly  # vs the crate (needs REFCLI)
bash tests/options_diff.sh inputs.txt                     # 25 option combinations vs the crate
cd rust && cargo test --release                           # Rust API on Scryer
python3 tests/engine_parity.py inputs.txt default itn flag tokens   # SWI vs Scryer
swipl tests/bench.pl tn default < inputs.txt              # speed (also: itn < spoken.txt)
cd rust && cargo run --release --example batch -- 2 < inputs.txt     # pool; UK_TN_ENGINE=swi with --features swi
```

The differential scripts need a reference binary built against the crate
(`REFCLI`): a short Rust program that reads lines and prints `normalize` for a
preset, options spec, `flag_uncertain`, `tokenize` or `split_sentences`.

## Test results

| Suite | SWI | Scryer |
|---|---|---|
| Crate golden files | 134/134 | — |
| Crate test inputs × 4 presets | 857/857 each | 857/857 each |
| Random corpus (`corpus_gen.py`) | 8,000/8,000 | 2,000/2,000 × 2 presets |
| 25 option combinations | all identical | all identical |
| `flag_uncertain` | 2,357/2,357 | 857/857 |
| Tokenizer, sentence splitter | all identical | all identical |
| ASR tolerance inputs | 965/965 | in the option runs |
| ITN round trip `ITN(TN(x)) == x` | 775/775 | — |
| ITN on the crate's inputs, spoken (default, tts) | read back 857/857 each | identical to SWI (857) |
| ITN on the random corpus, spoken (default, tts) | read back 2,000/2,000 each | — |

"Read back" means `normalize(denormalize(spoken)) == spoken`. Number words
left over after ITN: 25 of 857 lines (tts) and 38 (default) on the crate's
inputs, 60 and 76 of 2,000 on the corpus; nearly all are words that were
words in the original text too («п'ять»), or readings the crate produces that
no written form gives back.

The port matches the crate's quirks as well, on purpose: for example
`о 00:00` → *о опівночі* and `з 9:00 до 18:30` → *з дев'ять годин…*, as the
crate says them.

## Speed

Milliseconds per line, warm, one thread unless noted (`swipl tests/bench.pl
tn|itn`; the Rust `batch` example for the embedded engines). Inputs: the
crate's 857 test inputs; the 2,000-line random corpus; 300 paragraphs of
3–12 mixed sentences (`para`); 300 paragraphs of spoken text (`spoken`).

| | SWI | Rust + SWI | Rust + SWI, 2 threads | Rust + Scryer | Rust + Scryer, 2 threads |
|---|---|---|---|---|---|
| TN, crate inputs | 2.3 | 2.5 | 1.2 | 7.5 | 4.0 |
| TN, corpus | 5.7 | 6.1 | 3.1 | 21 | 11 |
| TN, para | 27 | 30 | 14 | 107 | 55 |
| TN, spoken | 12 | 12 | 5.8 | 43 | 22 |
| ITN, crate inputs | 15 | — | 7.9 | 53 | 26 |
| ITN, corpus | 22 | — | — | — | — |

Over the first optimization round, TN on SWI went from 12.8 to 2.3 ms on the
crate inputs and from 42 to 5.7 on the corpus; ITN from 87 to 15 and from
136 to 22. Scryer went from 57 to 7.5 ms (TN) and from 307 to 53 (ITN). The
test machine has 2 cores; pools scale with the number of cores, as each
worker runs on its own.

Loading takes about 0.5 s; the first sentences pay for compiling the regexes
they use (under 0.5 s on SWI, about 2–4 s on Scryer, where asserting the
generated clauses is slower). The crate itself takes a few ms a line.

Where the time went, and what changed:

- **Regexes are compiled to Prolog clauses.** Each pattern becomes a few
  generated predicates (`'$rxN'`), with runs of plain characters as one list
  unification, character classes as inline tests, the case flag resolved at
  compile time, and alternations, repetitions and lookbehinds as their own
  predicates. Searching jumps to positions whose character can start a match
  (a generated skip loop), and is skipped altogether when a literal that
  every match contains is missing from the text. Big alternations (hundreds
  of units or currencies) dispatch on the next character.
- **Only the live parts of a text are normalized.** Words that are plain
  Ukrainian (lowercase or capitalized, at most one trailing `,.!?:;`, not an
  abbreviation) are inert; the pipeline runs on the other words with 4 words
  of context on each side, and inert stretches pass through. Texts with
  quotes, brackets, markup or line breaks, ASR tolerance and user
  vocabularies take the whole-text path. `window=false` turns it off.
- **Batches in parallel**: per-call state is thread-local in SWI, and lazily
  built indexes are built before the workers start; in Rust each worker has
  its own engine.
- **Indexed lookups instead of scans**: compiled regexes by atom key,
  lowercase mapping, case forms of number words, ordinal stems, the ASR and
  English indexes, the fuzzy match (length-bounded candidates, O(n²) edit
  distance); cheap guards before costly passes (range patterns that need a
  number–separator–number sequence, currency codes only with Latin letters).
- **ITN**: candidates and quantities computed once per position; the preset
  that confirmed the last sentence is tried first.

Every change was checked against the same suites: the crate's goldens and
inputs, the random corpus, 1,500 mixed paragraphs and 600 spoken paragraphs
(all four presets, against the crate), all option combinations,
`flag_uncertain`, the tokenizer, ITN read-back, and SWI / Scryer / Rust+SWI
parity.

## Limits

- ITN gives back *a* written form that TN reads the same way, not always the
  original one: `ч. 2 ст. 19` comes back as `частина 2 стаття 19`, and
  ordinals below ten without a noun TN knows stay words (*третій квартал*).
  Word abbreviations, URLs and e-mail addresses spoken word by word, and
  IBANs stay as words. Where the crate's reading depends on wide context
  (some card numbers, phone numbers after a dash), the words stay too.
- Scryer 0.10 quirks worked around: operator atoms as operands need
  parentheses (`S == (',')`), one clause cannot hold a list of a few hundred
  compound terms, `bb_put/2` crashes the machine under load (so the Scryer
  key-value store uses facts), a list cell rebuilt on the tail of a string
  can fail to unify with a literal run (the regex skip loop returns the
  original list), and an abandoned query can crash the machine (every query
  is wrapped in `catch/3` and `once/1` and run to completion).
- The `swi` feature links `libswipl` (SWI-Prolog 9) and writes the program
  files to a temporary directory on first use (`UK_TN_PROLOG_DIR` to choose
  it). A Python wheel built with it needs SWI-Prolog installed.
- A `Normalizer` holds a Prolog machine and is not `Send`; use one per thread.

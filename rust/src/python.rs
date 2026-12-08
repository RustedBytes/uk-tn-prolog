//! Python bindings (feature `python`).
//!
//! ```python
//! import uk_tn_prolog as tn
//! n = tn.Normalizer()
//! n.normalize("5–7 кг", preset="tts_friendly")       # 'від п'яти до семи кілограмів'
//! n.normalize("14:30", colon_style="ratio")
//! n.normalize("Google", vocabulary={"Google": "гугл"})
//! n.denormalize("п'ять кілограмів")                  # '5 кг'
//! n.denormalize_asr("тисячу двісті гривень")         # '1200 грн'
//! n.flag_uncertain("12.03.2024")                     # [{'start': 0, 'stop': 10, ...}]
//! n.tokenize("Ціна 1 км."), n.split_sentences("Привіт. Як справи?")
//! ```
//!
//! A Normalizer owns a Prolog machine and must stay on the thread that made it.

use crate::{Options, Preset};
use pyo3::exceptions::PyValueError;
use pyo3::prelude::*;
use pyo3::types::{PyDict, PyList};
use std::collections::BTreeMap;

const BOOL_OPTIONS: &[&str] = &[
    "expand_known_acronyms",
    "spell_unknown_acronyms",
    "normalize_english_words",
    "transliterate_latin",
    "repair_homoglyphs",
    "validate_dates",
    "parse_thousand_separators",
    "normalize_network_addresses",
];
const ENUM_OPTIONS: &[&str] = &[
    "quote_style",
    "range_style",
    "phone_style",
    "symbol_style",
    "date_style",
    "colon_style",
    "numeric_date_order",
    "currency_symbol_policy",
    "input_tolerance",
];

fn preset(name: &str) -> PyResult<Preset> {
    Ok(match name {
        "default" => Preset::Default,
        "tts_friendly" => Preset::TtsFriendly,
        "conservative" => Preset::Conservative,
        "search_indexing" => Preset::SearchIndexing,
        _ => return Err(PyValueError::new_err(format!("unknown preset {name:?}"))),
    })
}

fn options(preset_name: &str, kwargs: Option<&Bound<'_, PyDict>>) -> PyResult<Options> {
    let mut o = Options { preset: preset(preset_name)?, ..Options::default() };
    let Some(kwargs) = kwargs else { return Ok(o) };
    for (k, v) in kwargs.iter() {
        let k: String = k.extract()?;
        if BOOL_OPTIONS.contains(&k.as_str()) {
            let b: bool = v.extract()?;
            let slot = match k.as_str() {
                "expand_known_acronyms" => &mut o.expand_known_acronyms,
                "spell_unknown_acronyms" => &mut o.spell_unknown_acronyms,
                "normalize_english_words" => &mut o.normalize_english_words,
                "transliterate_latin" => &mut o.transliterate_latin,
                "repair_homoglyphs" => &mut o.repair_homoglyphs,
                "validate_dates" => &mut o.validate_dates,
                "parse_thousand_separators" => &mut o.parse_thousand_separators,
                _ => &mut o.normalize_network_addresses,
            };
            *slot = Some(b);
        } else if ENUM_OPTIONS.contains(&k.as_str()) {
            let s: String = v.extract()?;
            if s.is_empty() || !s.chars().all(|c| c.is_ascii_lowercase() || c == '_') {
                return Err(PyValueError::new_err(format!("invalid value for {k}: {s:?}")));
            }
            let slot = match k.as_str() {
                "quote_style" => &mut o.quote_style,
                "range_style" => &mut o.range_style,
                "phone_style" => &mut o.phone_style,
                "symbol_style" => &mut o.symbol_style,
                "date_style" => &mut o.date_style,
                "colon_style" => &mut o.colon_style,
                "numeric_date_order" => &mut o.numeric_date_order,
                "currency_symbol_policy" => &mut o.currency_symbol_policy,
                _ => &mut o.input_tolerance,
            };
            *slot = Some(s);
        } else if k == "asr_vocabulary" {
            o.asr_vocabulary = v.extract()?;
        } else if k == "vocabulary" {
            let m: BTreeMap<String, String> = v.extract()?;
            o.vocabulary = m.into_iter().collect();
        } else {
            return Err(PyValueError::new_err(format!("unknown option {k:?}")));
        }
    }
    Ok(o)
}

/// Ukrainian text normalizer backed by an embedded Scryer Prolog machine.
#[pyclass(unsendable, module = "uk_tn_prolog")]
struct Normalizer(Backend);

/// The Prolog engine behind a Python object: Scryer always; SWI-Prolog
/// when the wheel was built with `--features python,swi`.
enum Backend {
    Scryer(crate::Normalizer),
    #[cfg(feature = "swi")]
    Swi(crate::SwiNormalizer),
}

macro_rules! with_tn {
    ($b:expr, $tn:ident => $e:expr) => {
        match $b {
            Backend::Scryer($tn) => $e,
            #[cfg(feature = "swi")]
            Backend::Swi($tn) => $e,
        }
    };
}

fn engine_name(engine: &str) -> PyResult<&'static str> {
    match engine {
        "scryer" => Ok("scryer"),
        #[cfg(feature = "swi")]
        "swi" => Ok("swi"),
        _ => Err(PyValueError::new_err(format!(
            "unknown or unavailable engine {engine:?} (this build has: {})",
            if cfg!(feature = "swi") { "scryer, swi" } else { "scryer" }
        ))),
    }
}

#[pymethods]
impl Normalizer {
    /// Normalizer(engine="scryer"); engine="swi" needs a build with SWI-Prolog.
    #[new]
    #[pyo3(signature = (engine = "scryer"))]
    fn new(engine: &str) -> PyResult<Self> {
        Ok(Normalizer(match engine_name(engine)? {
            #[cfg(feature = "swi")]
            "swi" => Backend::Swi(crate::SwiNormalizer::new()),
            _ => Backend::Scryer(crate::Normalizer::new()),
        }))
    }

    /// normalize(text, preset="default", **options) -> str
    #[pyo3(signature = (text, preset = "default", **options))]
    fn normalize(&mut self, text: &str, preset: &str, options: Option<&Bound<'_, PyDict>>) -> PyResult<String> {
        let o = self::options(preset, options)?;
        Ok(with_tn!(&mut self.0, tn => tn.normalize_with(text, &o)))
    }

    /// denormalize(text, preset=None) -> str: spoken words back to written
    /// form, checked against the default and tts_friendly presets (or one).
    #[pyo3(signature = (text, preset = None))]
    fn denormalize(&mut self, text: &str, preset: Option<&str>) -> PyResult<String> {
        Ok(match preset {
            None => with_tn!(&mut self.0, tn => tn.denormalize(text)),
            Some(p) => {
                let p = self::preset(p)?;
                with_tn!(&mut self.0, tn => tn.denormalize_preset(text, p))
            }
        })
    }

    /// denormalize_asr(text, drop_fillers=False) -> str: ITN for speech
    /// recognizer output (lowercase, no punctuation, colloquial numbers).
    #[pyo3(signature = (text, drop_fillers = false))]
    fn denormalize_asr(&mut self, text: &str, drop_fillers: bool) -> PyResult<String> {
        Ok(with_tn!(&mut self.0, tn => tn.denormalize_asr_with(text, drop_fillers)))
    }

    /// flag_uncertain(text, preset=None, **options) -> list[dict]. Without
    /// options every judgement call is reported; with them, resolved ones are omitted.
    #[pyo3(signature = (text, preset = None, **options))]
    fn flag_uncertain<'py>(
        &mut self,
        py: Python<'py>,
        text: &str,
        preset: Option<&str>,
        options: Option<&Bound<'py, PyDict>>,
    ) -> PyResult<Bound<'py, PyList>> {
        let spans = if preset.is_none() && options.is_none() {
            with_tn!(&mut self.0, tn => tn.flag_uncertain(text))
        } else {
            let o = self::options(preset.unwrap_or("default"), options)?;
            with_tn!(&mut self.0, tn => tn.flag_uncertain_with(text, &o))
        };
        let out = PyList::empty(py);
        for s in spans {
            let d = PyDict::new(py);
            d.set_item("start", s.start)?;
            d.set_item("stop", s.stop)?;
            d.set_item("text", s.text)?;
            d.set_item("reason", s.reason)?;
            d.set_item("category", s.category)?;
            d.set_item("severity", s.severity)?;
            out.append(d)?;
        }
        Ok(out)
    }

    /// tokenize(text) -> list[(start, stop, text)] with byte offsets.
    fn tokenize(&mut self, text: &str) -> Vec<(usize, usize, String)> {
        with_tn!(&mut self.0, tn => tn.tokenize(text)).into_iter().map(|s| (s.start, s.stop, s.text)).collect()
    }

    /// split_sentences(text) -> list[(start, stop, text)] with byte offsets.
    fn split_sentences(&mut self, text: &str) -> Vec<(usize, usize, String)> {
        with_tn!(&mut self.0, tn => tn.split_sentences(text)).into_iter().map(|s| (s.start, s.stop, s.text)).collect()
    }
}

/// A pool of worker threads, each with its own normalizer, for batches.
/// Pool(threads=None) uses one thread per CPU. The GIL is released while a
/// batch runs.
#[pyclass(module = "uk_tn_prolog")]
struct Pool(PoolBackend);

enum PoolBackend {
    Scryer(crate::NormalizerPool),
    #[cfg(feature = "swi")]
    Swi(crate::SwiPool),
}

macro_rules! with_pool {
    ($b:expr, $p:ident => $e:expr) => {
        match $b {
            PoolBackend::Scryer($p) => $e,
            #[cfg(feature = "swi")]
            PoolBackend::Swi($p) => $e,
        }
    };
}

#[pymethods]
impl Pool {
    /// Pool(threads=None, engine="scryer"): threads=None is one per CPU.
    #[new]
    #[pyo3(signature = (threads = None, engine = "scryer"))]
    fn new(threads: Option<usize>, engine: &str) -> PyResult<Self> {
        let n = threads
            .unwrap_or_else(|| std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1));
        Ok(Pool(match engine_name(engine)? {
            #[cfg(feature = "swi")]
            "swi" => PoolBackend::Swi(crate::SwiPool::new(n)),
            _ => PoolBackend::Scryer(crate::NormalizerPool::new(n)),
        }))
    }

    #[getter]
    fn threads(&self) -> usize {
        with_pool!(&self.0, p => p.threads())
    }

    /// normalize_batch(texts, preset="default", **options) -> list[str]
    #[pyo3(signature = (texts, preset = "default", **options))]
    fn normalize_batch(
        &self,
        py: Python<'_>,
        texts: Vec<String>,
        preset: &str,
        options: Option<&Bound<'_, PyDict>>,
    ) -> PyResult<Vec<String>> {
        let o = self::options(preset, options)?;
        Ok(py.allow_threads(|| with_pool!(&self.0, p => p.normalize_batch(&texts, &o))))
    }

    /// denormalize_batch(texts, preset=None) -> list[str]
    #[pyo3(signature = (texts, preset = None))]
    fn denormalize_batch(&self, py: Python<'_>, texts: Vec<String>, preset: Option<&str>) -> PyResult<Vec<String>> {
        let p = preset.map(self::preset).transpose()?;
        Ok(py.allow_threads(|| match p {
            None => with_pool!(&self.0, pl => pl.denormalize_batch(&texts)),
            Some(p) => with_pool!(&self.0, pl => pl.denormalize_batch_preset(&texts, p)),
        }))
    }

    /// denormalize_asr_batch(texts, drop_fillers=False) -> list[str]
    #[pyo3(signature = (texts, drop_fillers = false))]
    fn denormalize_asr_batch(&self, py: Python<'_>, texts: Vec<String>, drop_fillers: bool) -> Vec<String> {
        py.allow_threads(|| with_pool!(&self.0, pl => pl.denormalize_asr_batch(&texts, drop_fillers)))
    }
}

#[pymodule]
fn uk_tn_prolog(m: &Bound<'_, PyModule>) -> PyResult<()> {
    m.add_class::<Normalizer>()?;
    m.add_class::<Pool>()?;
    Ok(())
}

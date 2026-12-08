//! The public API on the embedded Scryer engine. Expected values come from the
//! ukrainian-tn crate (the full differential suites live in ../tests).

use uk_tn_prolog::{Normalizer, NormalizerPool, Options, Preset};

#[test]
fn api() {
    let mut tn = Normalizer::new();

    // TN, defaults and presets
    for (written, spoken) in [
        ("5 кг", "п'ять кілограмів"),
        ("Ціна 1 км.", "Ціна один кілометр."),
        ("21 користувач", "двадцять один користувач"),
        ("о 21:15", "о двадцять першій годині п'ятнадцять хвилин"),
        ("$1,234.56", "тисяча двісті тридцять чотири долари п'ятдесят шість центів"),
    ] {
        assert_eq!(tn.normalize(written), spoken, "TN of {written}");
    }
    assert_eq!(tn.normalize_preset("5–7 кг", Preset::TtsFriendly), "від п'яти до семи кілограмів");

    // explicit options override the preset
    let o = Options { range_style: Some("from_to".into()), ..Options::default() };
    assert_eq!(tn.normalize_with("5–7 кг", &o), "від п'яти до семи кілограмів");
    let o = Options { vocabulary: vec![("Google".into(), "гугл".into())], ..Options::default() };
    assert_eq!(tn.normalize_with("Google Drive", &o), "гугл дріве");

    // ITN
    assert_eq!(tn.denormalize("п'ять кілограмів"), "5 кг");
    assert_eq!(tn.denormalize("від п'яти до семи кілограмів"), "5–7 кг");
    assert_eq!(
        tn.denormalize("Два-три дні тому я купив п'ять кілограмів яблук за сто двадцять гривень."),
        "Два-три дні тому я купив 5 кг яблук за 120 грн."
    );
    assert_eq!(tn.denormalize("о пів на третю"), "о 2:30");
    assert_eq!(tn.denormalize_preset("перше травня", Preset::Default), "перше травня");

    // uncertainty spans: byte offsets, resolved by options
    let spans = tn.flag_uncertain("12.03.2024");
    assert_eq!(spans.len(), 1);
    assert_eq!((spans[0].start, spans[0].stop, spans[0].category.as_str()), (0, 10, "date"));
    let o = Options { numeric_date_order: Some("day_month_year".into()), ..Options::default() };
    assert!(tn.flag_uncertain_with("12.03.2024", &o).is_empty());

    // tokenizer and sentence splitter (byte offsets)
    let toks: Vec<_> = tn.tokenize("Ціна 1 км.").into_iter().map(|s| (s.start, s.stop, s.text)).collect();
    assert_eq!(toks[0], (0, 8, "Ціна".to_string()));
    assert_eq!(tn.split_sentences("Привіт. Як справи?").len(), 2);

    // text with quotes and backslashes reaches Prolog intact
    assert_eq!(tn.normalize(r#"він сказав "так" \ ні"#), r#"він сказав "так" \ ні"#);
}

#[test]
fn asr() {
    let mut tn = Normalizer::new();
    assert_eq!(tn.denormalize_asr("я заплатив тисячу двісті гривень"), "я заплатив 1200 грн");
    assert_eq!(tn.denormalize_asr("приходь о девятій тридцять"), "приходь о 9:30");
    assert_eq!(tn.denormalize_asr_with("ну е-е десь п'ятсот метрів", true), "ну десь 500 м");
    let pool = NormalizerPool::new(2);
    let out = pool.denormalize_asr_batch(&["купи півтора кілограма яблук", "сьогодні плюс двадцять три"], false);
    assert_eq!(out, vec!["купи 1,5 кг яблук", "сьогодні +23"]);
}

#[test]
fn pool_keeps_order_and_matches_single() {
    let texts: Vec<String> = ["5 кг", "Ціна 1 км.", "12.03.2024", "о 21:15", "$1,234.56", "5–7 кг"]
        .iter()
        .map(|s| s.to_string())
        .collect();
    let pool = uk_tn_prolog::NormalizerPool::new(2);
    let out = pool.normalize_batch(&texts, &Options::default());
    let mut tn = Normalizer::new();
    let single: Vec<String> = texts.iter().map(|t| tn.normalize(t)).collect();
    assert_eq!(out, single);
    let back = pool.denormalize_batch(&out);
    assert_eq!(back[0], "5 кг");
}

#[cfg(feature = "swi")]
#[test]
fn swi_engine_matches_scryer() {
    let texts = ["5 кг", "Ціна 1 км.", "12.03.2024 о 14:30 $5", "п'ять кілограмів"];
    let mut s = Normalizer::new();
    let mut w = uk_tn_prolog::SwiNormalizer::new();
    for t in texts {
        assert_eq!(s.normalize(t), w.normalize(t));
        assert_eq!(s.denormalize(t), w.denormalize(t));
        assert_eq!(s.flag_uncertain(t), w.flag_uncertain(t));
        assert_eq!(s.tokenize(t), w.tokenize(t));
    }
    let pool = uk_tn_prolog::SwiPool::new(2);
    let texts: Vec<String> = texts.iter().map(|t| t.to_string()).collect();
    let out = pool.normalize_batch(&texts, &Options::default());
    assert_eq!(out[0], "п'ять кілограмів");
}

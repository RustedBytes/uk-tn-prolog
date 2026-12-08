//! Parallel batch over stdin lines: `cargo run --release --example batch -- [THREADS] [itn]`
//! Runs the batch twice (the first pass loads the engines and compiles the
//! regexes), prints the second run's results in input order and both times.
use std::io::{self, BufRead, Write};
use std::time::Instant;
use uk_tn_prolog::{Engine, Options, Pool};

fn main() {
    match std::env::var("UK_TN_ENGINE").as_deref() {
        #[cfg(feature = "swi")]
        Ok("swi") => run::<uk_tn_prolog::SwiEngine>(),
        _ => run::<uk_tn_prolog::ScryerEngine>(),
    }
}

fn run<E: Engine + 'static>() {
    let threads: usize = std::env::args().nth(1).and_then(|s| s.parse().ok()).unwrap_or(2);
    let itn = std::env::args().nth(2).as_deref() == Some("itn");
    let lines: Vec<String> = io::stdin().lock().lines().map(|l| l.unwrap()).collect();
    let pool = Pool::<E>::new(threads);
    let t0 = Instant::now();
    let _ = if itn { pool.denormalize_batch(&lines) } else { pool.normalize_batch(&lines, &Options::default()) };
    let first = t0.elapsed().as_secs_f64();
    let t = Instant::now();
    let out = if itn { pool.denormalize_batch(&lines) } else { pool.normalize_batch(&lines, &Options::default()) };
    let dt = t.elapsed().as_secs_f64();
    let mut o = io::stdout().lock();
    for l in out {
        writeln!(o, "{l}").unwrap();
    }
    let n = lines.len() as f64;
    eprintln!(
        "{} lines, {threads} threads: first pass (with loading) {:.1} ms/line, warm {:.1} ms/line",
        lines.len(),
        first * 1000.0 / n,
        dt * 1000.0 / n
    );
}

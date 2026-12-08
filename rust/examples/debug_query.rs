// Dev tool: consult the program, run each stdin line as a query, print the
// first answers and the time the query took.
use scryer_prolog::MachineBuilder;
use std::io::BufRead;
use std::time::Instant;
fn main() {
    if std::env::args().nth(1).as_deref() == Some("--dump") {
        print!("{}", uk_tn_prolog::program());
        return;
    }
    let mut m = MachineBuilder::default().build();
    m.consult_module_string("uk_tn", uk_tn_prolog::program());
    for q in std::io::stdin().lock().lines() {
        let q = q.unwrap();
        let t = Instant::now();
        let answers: Vec<_> = m.run_query(q.clone()).take(3).collect();
        println!("?- {q}   [{:.3} s]", t.elapsed().as_secs_f64());
        for a in answers.iter().take(1) {
            let s = format!("{a:?}");
            println!("  {}", s.chars().take(200).collect::<String>());
        }
    }
}

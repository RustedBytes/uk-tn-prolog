// With the `swi` feature, link libswipl: from SWIPL_LIB_DIR, or the directory
// `swipl --dump-runtime-variables` reports, or the default library path.
fn main() {
    println!("cargo:rerun-if-env-changed=SWIPL_LIB_DIR");
    if std::env::var_os("CARGO_FEATURE_SWI").is_none() {
        return;
    }
    if let Some(dir) = std::env::var_os("SWIPL_LIB_DIR") {
        println!("cargo:rustc-link-search=native={}", dir.to_string_lossy());
        return;
    }
    if let Ok(out) = std::process::Command::new("swipl").arg("--dump-runtime-variables").output() {
        let text = String::from_utf8_lossy(&out.stdout);
        for line in text.lines() {
            if let Some(v) = line.strip_prefix("PLLIBSWIPL=\"") {
                if let Some(dir) = std::path::Path::new(v.trim_end_matches("\";")).parent() {
                    println!("cargo:rustc-link-search=native={}", dir.display());
                }
            }
        }
    }
}

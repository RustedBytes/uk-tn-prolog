//! SWI-Prolog backend (feature `swi`): the same `.pl` files run on an
//! embedded SWI-Prolog (`libswipl`), about 3× faster than Scryer, at the
//! cost of a C library dependency.
//!
//! The sources and lexicons are compiled into the binary and written to a
//! private directory on first use (`$UK_TN_PROLOG_DIR`, or the system temp
//! directory), then loaded once per process. Every thread that uses an
//! [`SwiEngine`] gets its own Prolog engine; the loaded program is shared.
//!
//! ```no_run
//! use uk_tn_prolog::SwiNormalizer;
//! let mut tn = SwiNormalizer::new();
//! assert_eq!(tn.normalize("5 кг"), "п'ять кілограмів");
//! ```

use crate::{Engine, Pool, Substring, Tn, UncertainSpan, LEXICON_FILES, SOURCES};
use std::ffi::{c_char, c_int, c_void, CString};
use std::marker::PhantomData;
use std::path::PathBuf;
use std::sync::OnceLock;

/// The normalizer on embedded SWI-Prolog.
pub type SwiNormalizer = Tn<SwiEngine>;
/// A pool of SWI normalizers: one Prolog thread (engine) per worker, one
/// shared database.
pub type SwiPool = Pool<SwiEngine>;

type TermT = usize;
type FidT = usize;
type PredicateT = *mut c_void;
type ModuleT = *mut c_void;

const PL_ATOM: c_int = 2;
const PL_STRING: c_int = 6;
const REP_UTF8: u32 = 0x0010_0000;
const CVT_STRING: u32 = 0x0000_0002;
const CVT_LIST: u32 = 0x0000_0004;
const BUF_STACK: u32 = 0x0001_0000;
const PL_Q_NODEBUG: c_int = 0x0004;
const PL_Q_CATCH_EXCEPTION: c_int = 0x0008;

#[link(name = "swipl")]
extern "C" {
    fn PL_initialise(argc: c_int, argv: *mut *mut c_char) -> c_int;
    fn PL_is_initialised(argc: *mut c_int, argv: *mut *mut *mut c_char) -> c_int;
    fn PL_thread_self() -> c_int;
    fn PL_thread_attach_engine(attr: *mut c_void) -> c_int;
    fn PL_thread_destroy_engine() -> c_int;
    fn PL_open_foreign_frame() -> FidT;
    fn PL_discard_foreign_frame(fid: FidT);
    fn PL_new_term_refs(n: c_int) -> TermT;
    fn PL_put_chars(t: TermT, flags: c_int, len: usize, s: *const c_char) -> c_int;
    fn PL_get_nchars(t: TermT, len: *mut usize, s: *mut *mut c_char, flags: u32) -> c_int;
    fn PL_predicate(name: *const c_char, arity: c_int, module: *const c_char) -> PredicateT;
    fn PL_call_predicate(m: ModuleT, flags: c_int, pred: PredicateT, t0: TermT) -> c_int;
}

/// The Prolog side of the bridge: goal texts in, `Out` as text out (spans and
/// substrings as fields separated by U+001F, records by U+001E).
const BRIDGE: &str = r#":- module(rs_bridge, [rs_text/2, rs_spans/2, rs_subs/2]).
:- encoding(utf8).
:- use_module(tn).
:- use_module(pipeline).
:- use_module(itn).
:- use_module(passes/uncertainty).
:- use_module(passes/rozpodil).
:- set_prolog_flag(double_quotes, chars).

rs_out(Text, Out) :-
    term_string(G, Text, [variable_names(Vs), module(rs_bridge)]),
    memberchk('Out'=Out, Vs),
    catch(once(G), _, fail).

rs_text(Text, S) :- rs_out(Text, Out), is_list(Out), string_chars(S, Out).

rs_spans(Text, S) :-
    ( rs_out(Text, Out) -> true ; Out = [] ),
    findall(R, ( member(span(A, B, T, Re, C, V), Out),
                 format(string(R), "~d\x1f\~d\x1f\~s\x1f\~s\x1f\~w\x1f\~w", [A, B, T, Re, C, V]) ), Rs),
    atomic_list_concat(Rs, '\x1e\', S0), atom_string(S0, S).

rs_subs(Text, S) :-
    ( rs_out(Text, Out) -> true ; Out = [] ),
    findall(R, ( member(sub(A, B, T), Out), format(string(R), "~d\x1f\~d\x1f\~s", [A, B, T]) ), Rs),
    atomic_list_concat(Rs, '\x1e\', S0), atom_string(S0, S).
"#;

/// The directory holding the program, written once per process.
fn program_dir() -> &'static PathBuf {
    static DIR: OnceLock<PathBuf> = OnceLock::new();
    DIR.get_or_init(|| {
        let base = std::env::var_os("UK_TN_PROLOG_DIR")
            .map(PathBuf::from)
            .unwrap_or_else(|| std::env::temp_dir().join(format!("uk-tn-prolog-{}", env!("CARGO_PKG_VERSION"))));
        let dir = base.join(format!("p{}", std::process::id()));
        let files = SOURCES
            .iter()
            .chain(LEXICON_FILES.iter())
            .copied()
            .chain([("tn.pl", include_str!("../../tn.pl")), ("rs_bridge.pl", BRIDGE)]);
        for (name, text) in files {
            let path = dir.join(name);
            std::fs::create_dir_all(path.parent().unwrap()).expect("create the program directory");
            std::fs::write(&path, text).expect("write the program files");
        }
        dir
    })
}

/// Initializes SWI-Prolog and loads the program, once per process.
fn init() {
    static INIT: OnceLock<()> = OnceLock::new();
    INIT.get_or_init(|| unsafe {
        let dir = program_dir();
        if PL_is_initialised(std::ptr::null_mut(), std::ptr::null_mut()) == 0 {
            let args: Vec<CString> = ["uk_tn_prolog", "-q", "--no-signals", "--no-packs"]
                .iter()
                .map(|a| CString::new(*a).unwrap())
                .collect();
            let mut argv: Vec<*mut c_char> = args.iter().map(|a| a.as_ptr() as *mut c_char).collect();
            argv.push(std::ptr::null_mut());
            assert!(PL_initialise(args.len() as c_int, argv.as_mut_ptr()) != 0, "SWI-Prolog did not start");
            std::mem::forget(args);
        }
        let bridge = dir.join("rs_bridge.pl");
        let goal = format!(
            "set_prolog_flag(encoding, utf8), use_module({}), tn:ensure_lexicon, tn:warm_up",
            quoted_atom(&bridge.to_string_lossy())
        );
        assert!(call_goal(&goal), "uk-tn-prolog: the Prolog program did not load from {}", dir.display());
    });
}

fn quoted_atom(s: &str) -> String {
    format!("'{}'", s.replace('\\', "\\\\").replace('\'', "\\'"))
}

/// Calls a goal given as text (setup only), through `rs_call_text/1`.
unsafe fn call_goal(goal: &str) -> bool {
    ensure_helper();
    let fid = PL_open_foreign_frame();
    let t = PL_new_term_refs(1);
    let pred = PL_predicate(c"rs_call_text".as_ptr(), 1, c"user".as_ptr());
    let ok = put_text(t, goal)
        && PL_call_predicate(std::ptr::null_mut(), PL_Q_NODEBUG | PL_Q_CATCH_EXCEPTION, pred, t) != 0;
    PL_discard_foreign_frame(fid);
    ok
}

/// `rs_call_text(+Text)`: reads and calls a goal; defined through
/// `consult` of a tiny in-memory file the first time.
unsafe fn ensure_helper() {
    static HELPER: OnceLock<()> = OnceLock::new();
    HELPER.get_or_init(|| {
        let dir = program_dir();
        let path = dir.join("rs_helper.pl");
        std::fs::write(
            &path,
            ":- module(rs_helper, []).\nuser:rs_call_text(T) :- term_string(G, T), call(G).\n",
        )
        .expect("write the helper");
        // load_files/1 is in system: call it directly through PL_call_predicate.
        let fid = PL_open_foreign_frame();
        let t = PL_new_term_refs(1);
        let pred = PL_predicate(c"load_files".as_ptr(), 1, c"system".as_ptr());
        let p = CString::new(path.to_string_lossy().as_bytes()).unwrap();
        let ok = PL_put_chars(t, PL_ATOM | REP_UTF8 as c_int, p.as_bytes().len(), p.as_ptr()) != 0
            && PL_call_predicate(std::ptr::null_mut(), PL_Q_NODEBUG | PL_Q_CATCH_EXCEPTION, pred, t) != 0;
        assert!(ok, "uk-tn-prolog: could not load the SWI helper");
        PL_discard_foreign_frame(fid);
    });
}

unsafe fn put_text(t: TermT, s: &str) -> bool {
    PL_put_chars(t, PL_STRING | REP_UTF8 as c_int, s.len(), s.as_ptr() as *const c_char) != 0
}

unsafe fn get_text(t: TermT) -> Option<String> {
    let mut len = 0usize;
    let mut p: *mut c_char = std::ptr::null_mut();
    if PL_get_nchars(t, &mut len, &mut p, CVT_STRING | CVT_LIST | BUF_STACK | REP_UTF8) == 0 {
        return None;
    }
    let bytes = std::slice::from_raw_parts(p as *const u8, len);
    Some(String::from_utf8_lossy(bytes).into_owned())
}

/// An SWI-Prolog engine attached to the current thread.
pub struct SwiEngine {
    attached: bool,
    // An engine belongs to the thread that attached it.
    _not_send: PhantomData<*const ()>,
}

impl SwiEngine {
    /// Calls `rs_bridge:Pred(GoalText, Out)` and returns `Out` as text.
    fn bridge(&mut self, pred: &'static std::ffi::CStr, goal: &str) -> Option<String> {
        unsafe {
            let fid = PL_open_foreign_frame();
            let t = PL_new_term_refs(2);
            let p = PL_predicate(pred.as_ptr(), 2, c"rs_bridge".as_ptr());
            let out = if put_text(t, goal)
                && PL_call_predicate(std::ptr::null_mut(), PL_Q_NODEBUG | PL_Q_CATCH_EXCEPTION, p, t) != 0
            {
                get_text(t + 1)
            } else {
                None
            };
            PL_discard_foreign_frame(fid);
            out
        }
    }
}

impl Engine for SwiEngine {
    fn load() -> Self {
        init();
        let attached = unsafe {
            if PL_thread_self() == -1 {
                assert!(PL_thread_attach_engine(std::ptr::null_mut()) >= 0, "could not attach a Prolog engine");
                true
            } else {
                false
            }
        };
        Self { attached, _not_send: PhantomData }
    }

    fn text(&mut self, goal: &str) -> Option<String> {
        self.bridge(c"rs_text", goal.trim_end().trim_end_matches('.'))
    }

    fn spans(&mut self, goal: &str) -> Vec<UncertainSpan> {
        let Some(s) = self.bridge(c"rs_spans", goal.trim_end().trim_end_matches('.')) else { return Vec::new() };
        records(&s)
            .filter_map(|f| {
                (f.len() == 6).then(|| UncertainSpan {
                    start: f[0].parse().unwrap_or(0),
                    stop: f[1].parse().unwrap_or(0),
                    text: f[2].to_owned(),
                    reason: f[3].to_owned(),
                    category: f[4].to_owned(),
                    severity: f[5].to_owned(),
                })
            })
            .collect()
    }

    fn subs(&mut self, goal: &str) -> Vec<Substring> {
        let Some(s) = self.bridge(c"rs_subs", goal.trim_end().trim_end_matches('.')) else { return Vec::new() };
        records(&s)
            .filter_map(|f| {
                (f.len() == 3).then(|| Substring {
                    start: f[0].parse().unwrap_or(0),
                    stop: f[1].parse().unwrap_or(0),
                    text: f[2].to_owned(),
                })
            })
            .collect()
    }
}

fn records(s: &str) -> impl Iterator<Item = Vec<&str>> {
    s.split('\u{1e}').filter(|r| !r.is_empty()).map(|r| r.split('\u{1f}').collect())
}

impl Drop for SwiEngine {
    fn drop(&mut self) {
        if self.attached {
            unsafe {
                PL_thread_destroy_engine();
            }
        }
    }
}

//! Parallel batches: a pool of worker threads, each with its own Prolog
//! machine (a [`Normalizer`] is not `Send`, so each lives on its thread).
//! Loading a machine costs about 0.5 s and the first sentences compile the
//! regexes they use, so keep a pool and reuse it.
//!
//! ```no_run
//! use uk_tn_prolog::{NormalizerPool, Options};
//! let pool = NormalizerPool::new(4);
//! let out = pool.normalize_batch(&["5 кг".to_string(), "14:30".to_string()], &Options::default());
//! ```

use crate::{Engine, Options, Preset, ScryerEngine, Tn};
use std::marker::PhantomData;
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;

enum Task {
    Normalize(String, Arc<Options>),
    Denormalize(String, Option<Preset>),
    DenormalizeAsr(String, bool),
}

struct Job {
    index: usize,
    task: Task,
    reply: Sender<(usize, String)>,
}

/// A fixed set of worker threads with one normalizer (one Prolog engine)
/// each.
pub struct Pool<E: Engine> {
    jobs: Mutex<Option<Sender<Job>>>,
    workers: Vec<JoinHandle<()>>,
    engine: PhantomData<fn() -> E>,
}

/// A pool of Scryer normalizers.
pub type NormalizerPool = Pool<ScryerEngine>;

impl<E: Engine + 'static> Pool<E> {
    /// Starts `threads` workers (at least one). Each loads its machine in the
    /// background; the first batch waits for them.
    pub fn new(threads: usize) -> Self {
        let (tx, rx) = channel::<Job>();
        let rx = Arc::new(Mutex::new(rx));
        let workers = (0..threads.max(1))
            .map(|_| {
                let rx: Arc<Mutex<Receiver<Job>>> = Arc::clone(&rx);
                std::thread::spawn(move || {
                    let mut tn = Tn::<E>::new();
                    loop {
                        let job = { rx.lock().unwrap().recv() };
                        let Ok(job) = job else { break };
                        let out = match job.task {
                            Task::Normalize(text, opts) => tn.normalize_with(&text, &opts),
                            Task::Denormalize(text, None) => tn.denormalize(&text),
                            Task::Denormalize(text, Some(p)) => tn.denormalize_preset(&text, p),
                            Task::DenormalizeAsr(text, drop) => tn.denormalize_asr_with(&text, drop),
                        };
                        let _ = job.reply.send((job.index, out));
                    }
                })
            })
            .collect();
        Self { jobs: Mutex::new(Some(tx)), workers, engine: PhantomData }
    }

    /// A pool with one worker per available CPU.
    pub fn with_available_parallelism() -> Self {
        Self::new(std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1))
    }

    /// Number of worker threads.
    pub fn threads(&self) -> usize {
        self.workers.len()
    }

    fn run(&self, tasks: impl Iterator<Item = Task>) -> Vec<String> {
        let (reply, results) = channel();
        let mut n = 0;
        {
            let guard = self.jobs.lock().unwrap();
            let jobs = guard.as_ref().expect("pool is running");
            for (index, task) in tasks.enumerate() {
                jobs.send(Job { index, task, reply: reply.clone() }).expect("workers are alive");
                n += 1;
            }
        }
        drop(reply);
        let mut out = vec![String::new(); n];
        for (i, s) in results.iter().take(n) {
            out[i] = s;
        }
        out
    }

    /// Text -> spoken words for every text, in order.
    pub fn normalize_batch<S: AsRef<str>>(&self, texts: &[S], options: &Options) -> Vec<String> {
        let opts = Arc::new(options.clone());
        self.run(texts.iter().map(|t| Task::Normalize(t.as_ref().to_owned(), Arc::clone(&opts))))
    }

    /// Spoken words -> text for every text, in order.
    pub fn denormalize_batch<S: AsRef<str>>(&self, texts: &[S]) -> Vec<String> {
        self.run(texts.iter().map(|t| Task::Denormalize(t.as_ref().to_owned(), None)))
    }

    /// ASR inverse normalization ([`Tn::denormalize_asr_with`]) for every text.
    pub fn denormalize_asr_batch<S: AsRef<str>>(&self, texts: &[S], drop_fillers: bool) -> Vec<String> {
        self.run(texts.iter().map(|t| Task::DenormalizeAsr(t.as_ref().to_owned(), drop_fillers)))
    }

    /// Inverse normalization checked against one preset, for every text.
    pub fn denormalize_batch_preset<S: AsRef<str>>(&self, texts: &[S], preset: Preset) -> Vec<String> {
        self.run(texts.iter().map(|t| Task::Denormalize(t.as_ref().to_owned(), Some(preset))))
    }
}

impl<E: Engine> Drop for Pool<E> {
    fn drop(&mut self) {
        self.jobs.lock().unwrap().take();
        for w in self.workers.drain(..) {
            let _ = w.join();
        }
    }
}

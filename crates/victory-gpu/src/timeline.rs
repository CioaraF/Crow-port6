//! Diagnostics: a timeline of a few frames. `VICTORY_TIMELINE=<file>` writes
//! one, from the first present after `VICTORY_TIMELINE_AT` seconds (60) on
//! and for `VICTORY_TIMELINE_FRAMES` frames (3);
//! `VICTORY_TIMELINE=<from s>[+<from s>..],<frames>,<file>` one for each of
//! the times (each in a file of its own, the second in its name): a Chrome trace (JSON, for
//! `chrome://tracing` or Perfetto) and beside it a text summary (`.txt`)
//! with the chain of work and waits each frame's present came out of.
//!
//! What is recorded while it runs, by every thread:
//! - spans of ours ([`span`]): the title's calls, the submitting thread's
//!   stages, the relay's, the pools' jobs, texture and streaming work;
//! - waits and the wake-ups that end them ([`hooks`]): the functions the
//!   title's threads wait with (its imports are bound to wrappers) and those
//!   our own code does (the entries of our own import table: every contended
//!   lock, condition and park of the standard library is a `WaitOnAddress`),
//!   each with the thread that woke it and where it waited;
//! - kernel calls on the address space that took long;
//! - the card: when each submission began and ended on it (timestamps).
//!
//! Without the variable nothing is wrapped and a span is one load of a
//! flag; a build without `diagnostics` has nothing of it.

#[cfg(all(windows, feature = "diagnostics"))]
mod hooks;
#[cfg(all(windows, feature = "diagnostics"))]
mod record;
#[cfg(all(windows, feature = "diagnostics"))]
mod report;

#[cfg(all(windows, feature = "diagnostics"))]
pub use hooks::import;
#[cfg(all(windows, feature = "diagnostics"))]
pub use record::{Span, span};
#[cfg(all(windows, feature = "diagnostics"))]
pub(crate) use record::{called, card_wait, on, polled, presented, sent_on, ticks, title_thread, told};

/// A span of ours: from where it is made until it is dropped. Without the diagnostics build it
/// records nothing, unless `VICTORY_SPAN_TIMES=1` ([`span_times`]): then its time is summed by
/// name and [`span_line`] writes the costliest names on the frame line.
#[cfg(not(all(windows, feature = "diagnostics")))]
pub struct Span {
    name: &'static str,
    began: Option<std::time::Instant>,
}

#[cfg(not(all(windows, feature = "diagnostics")))]
impl Span {
    /// The span ends here and another begins.
    #[inline(always)]
    pub fn next(&mut self, name: &'static str) {
        self.close();
        self.name = name;
        self.began = span_times::on().then(std::time::Instant::now);
    }

    /// The span ends here.
    #[inline(always)]
    pub fn end(self) {}

    #[inline(always)]
    fn close(&mut self) {
        if let Some(began) = self.began.take() {
            span_times::add(self.name, began.elapsed().as_nanos() as u64);
        }
    }
}

#[cfg(not(all(windows, feature = "diagnostics")))]
impl Drop for Span {
    #[inline(always)]
    fn drop(&mut self) {
        self.close();
    }
}

/// A span named `name`.
#[cfg(not(all(windows, feature = "diagnostics")))]
#[inline(always)]
pub fn span(name: &'static str) -> Span {
    Span { name, began: span_times::on().then(std::time::Instant::now) }
}

/// `VICTORY_SPAN_TIMES=1` (off by default): the release build's spans timed and summed by name,
/// so the frame line can say where the submitting thread's time goes beyond the stages that
/// have timers of their own. Each span costs a clock read at each end and one uncontended lock.
/// Spans nest (a stage inside another is counted in both); the line says how many times each
/// ran a frame.
#[cfg(not(all(windows, feature = "diagnostics")))]
mod span_times {
    use std::collections::HashMap;
    use std::sync::Mutex;
    use std::sync::atomic::{AtomicU8, Ordering};

    /// 0 off, 1 on, 2 not read yet.
    static ON: AtomicU8 = AtomicU8::new(2);
    static SUMS: Mutex<Option<HashMap<&'static str, (u64, u64)>>> = Mutex::new(None);

    #[inline(always)]
    pub(super) fn on() -> bool {
        match ON.load(Ordering::Relaxed) {
            0 => false,
            1 => true,
            _ => read(),
        }
    }

    #[cold]
    fn read() -> bool {
        let on = std::env::var_os("VICTORY_SPAN_TIMES").is_some_and(|v| v == "1");
        ON.store(u8::from(on), Ordering::Relaxed);
        if on {
            tracing::info!("the release build's spans are timed and summed by name (VICTORY_SPAN_TIMES=1)");
        }
        on
    }

    pub(super) fn add(name: &'static str, nanos: u64) {
        let mut sums = SUMS.lock().unwrap_or_else(|e| e.into_inner());
        let entry = sums.get_or_insert_with(HashMap::new).entry(name).or_default();
        entry.0 += nanos;
        entry.1 += 1;
    }

    /// What was summed since the last call, costliest first: (name, ns, count).
    pub(super) fn take() -> Vec<(&'static str, u64, u64)> {
        let taken = SUMS.lock().unwrap_or_else(|e| e.into_inner()).take().unwrap_or_default();
        let mut all: Vec<_> = taken.into_iter().map(|(name, (ns, n))| (name, ns, n)).collect();
        all.sort_by_key(|e| std::cmp::Reverse(e.1));
        all
    }
}

/// The frame line's part for `VICTORY_SPAN_TIMES=1`: the 30 costliest span names since the last
/// line, in ms a frame and runs a frame (`frames`: frames since the last line).
#[cfg(not(all(windows, feature = "diagnostics")))]
pub fn span_line(frames: f64) {
    if !span_times::on() || frames <= 0.0 {
        return;
    }
    let all = span_times::take();
    if all.is_empty() {
        return;
    }
    let shown: Vec<String> = all
        .iter()
        .take(30)
        .map(|(name, ns, n)| format!("{:.2} ms {:.0}x {name}", *ns as f64 / 1e6 / frames, *n as f64 / frames))
        .collect();
    tracing::info!("spans per frame (VICTORY_SPAN_TIMES), costliest first: {}", shown.join(" | "));
}

/// The diagnostics build has its own timeline (`VICTORY_TIMELINE`).
#[cfg(all(windows, feature = "diagnostics"))]
pub fn span_line(_frames: f64) {}

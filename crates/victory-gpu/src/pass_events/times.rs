//! How long the card works on each run of a title list's draws or dispatches
//! under one pipeline (named by its stages, as the log names host pipelines),
//! on our work inside the title's lists (`ours: <kind>`), on our own lists
//! (`ours list: <name>`), and, with `VICTORY_TITLE_EVENTS=1`, inside each of
//! the title's events, named as the title names them (`VICTORY_EVENT_TIMES=1`;
//! off by default). A diagnostic of the release build: a timestamp of the
//! card's goes into the host list where a run begins and ends; the list's close
//! resolves them into memory the PC reads, and its reset (every submission of
//! it has run) reads them and adds each run's ticks to its name's sum. The
//! frame line writes the costliest names, per frame.
//!
//! The runs of a list follow one another and do not overlap; the title's
//! events nest. A run's time is the card's time from its begin to its end,
//! other work the card runs at the same time (another queue's) included.

use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_SAMPLE_DESC;

/// `VICTORY_EVENT_TIMES=1`, and the title's events reach the host lists
/// (`VICTORY_TITLE_EVENTS=1`), read once.
pub(crate) fn on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| crate::switch::on("VICTORY_EVENT_TIMES"))
}

/// Timestamps a host list keeps between two resets; events past them go untimed.
const SLOTS: u32 = 2048;

/// Ticks and count by name since the last [`line`].
static TOTALS: Mutex<Option<HashMap<String, (u64, u64)>>> = Mutex::new(None);

/// One host list's timestamps.
#[derive(Default)]
pub(crate) struct Times {
    /// The query heap and the read-back buffer, made at the list's first event.
    kept: Option<(ID3D12QueryHeap, ID3D12Resource)>,
    next: u32,
    /// Events open now: name and begin slot (`u32::MAX`: not timed).
    open: Vec<(String, u32)>,
    /// Events ended in the list: name, begin and end slots.
    done: Vec<(String, u32, u32)>,
    /// Slots the close resolved (0: none).
    resolved: u32,
    /// The run timed now: its name and begin slot.
    run: Option<(String, u32)>,
    /// The title's pipeline set last in the list (a run's name), and our work inside it now.
    pipeline: String,
    inline: u32,
}

// SAFETY: free-threaded D3D12 objects, used behind the list's lock.
unsafe impl Send for Times {}

impl Times {
    fn stamp(&mut self, list: &ID3D12GraphicsCommandList) -> Option<u32> {
        if self.next >= SLOTS {
            return None;
        }
        if self.kept.is_none() {
            self.kept = make();
        }
        let (heap, _) = self.kept.as_ref()?;
        let slot = self.next;
        self.next += 1;
        // SAFETY: an open list and our query heap, `slot` within it.
        unsafe { list.EndQuery(heap, D3D12_QUERY_TYPE_TIMESTAMP, slot) };
        Some(slot)
    }

    /// The run timed now becomes `name`'s (unless it is that already).
    fn switch_to(&mut self, list: &ID3D12GraphicsCommandList, name: String) {
        if self.run.as_ref().is_some_and(|(n, _)| *n == name) {
            return;
        }
        self.end_run(list);
        if let Some(slot) = self.stamp(list) {
            self.run = Some((name, slot));
        }
    }

    fn end_run(&mut self, list: &ID3D12GraphicsCommandList) {
        if let Some((name, begun)) = self.run.take()
            && let Some(ended) = self.stamp(list)
        {
            self.done.push((name, begun, ended));
        }
    }

    /// The list begins to record for `name` (a title list, or one of ours), unless it has begun.
    pub(crate) fn list_begins(&mut self, list: &ID3D12GraphicsCommandList, name: String) {
        if self.run.is_some() {
            return;
        }
        self.pipeline.clear();
        self.inline = 0;
        self.switch_to(list, name);
    }

    /// The title's list sets a pipeline (`label`, as a run's name).
    pub(crate) fn pipeline_set(&mut self, list: &ID3D12GraphicsCommandList, label: String) {
        self.pipeline = label;
        if self.inline == 0 {
            let name = self.pipeline.clone();
            self.switch_to(list, name);
        }
    }

    /// Our work `name` begins inside the list.
    pub(crate) fn inline_begin(&mut self, list: &ID3D12GraphicsCommandList, name: &str) {
        self.inline += 1;
        if self.inline == 1 {
            self.switch_to(list, format!("ours: {name}"));
        }
    }

    /// Our work inside the list ends: the title's pipeline's run goes on.
    pub(crate) fn inline_end(&mut self, list: &ID3D12GraphicsCommandList) {
        self.inline = self.inline.saturating_sub(1);
        if self.inline == 0 {
            let name = if self.pipeline.is_empty() {
                "title: before its first pipeline".to_owned()
            } else {
                self.pipeline.clone()
            };
            self.switch_to(list, name);
        }
    }

    /// One of the title's events begins in `list` (open).
    pub(crate) fn begin(&mut self, list: &ID3D12GraphicsCommandList, metadata: u32, data: &[u8]) {
        let slot = self.stamp(list).unwrap_or(u32::MAX);
        self.open.push((name(metadata, data), slot));
    }

    /// The innermost of the title's events open in `list` ends.
    pub(crate) fn end(&mut self, list: &ID3D12GraphicsCommandList) {
        let Some((name, begun)) = self.open.pop() else {
            return;
        };
        if begun == u32::MAX {
            return;
        }
        if let Some(ended) = self.stamp(list) {
            self.done.push((name, begun, ended));
        }
    }

    /// `list` closes: events still open end, and the stamps go where the PC reads them.
    pub(crate) fn close(&mut self, list: &ID3D12GraphicsCommandList) {
        self.end_run(list);
        while !self.open.is_empty() {
            self.end(list);
        }
        if self.next > 0
            && let Some((heap, back)) = &self.kept
        {
            // SAFETY: an open list, our heap and read-back buffer, `next` slots written.
            unsafe {
                list.ResolveQueryData(heap, D3D12_QUERY_TYPE_TIMESTAMP, 0, self.next, back, 0)
            };
            self.resolved = self.next;
        }
    }

    /// The list is reset, every submission of it has run: its events' ticks go
    /// to their names' sums, and the list starts over.
    pub(crate) fn harvest(&mut self) {
        if self.resolved > 0
            && !self.done.is_empty()
            && let Some((_, back)) = &self.kept
        {
            let n = self.resolved as usize;
            let mut at: *mut std::ffi::c_void = std::ptr::null_mut();
            let range = D3D12_RANGE {
                Begin: 0,
                End: n * 8,
            };
            // SAFETY: our read-back buffer, mapped for reading the resolved slots.
            if unsafe { back.Map(0, Some(&range), Some(&mut at)) }.is_ok() && !at.is_null() {
                // SAFETY: `n` ticks were resolved there and the card is done with them.
                let ticks = unsafe { std::slice::from_raw_parts(at.cast::<u64>(), n) };
                let mut totals = TOTALS.lock().unwrap_or_else(|e| e.into_inner());
                let totals = totals.get_or_insert_with(HashMap::new);
                for (name, begun, ended) in self.done.drain(..) {
                    let (b, e) = (begun as usize, ended as usize);
                    if b < n && e < n && ticks[e] >= ticks[b] && ticks[b] != 0 {
                        let sum = totals.entry(name).or_default();
                        sum.0 += ticks[e] - ticks[b];
                        sum.1 += 1;
                    }
                }
                // SAFETY: as mapped; nothing written.
                unsafe { back.Unmap(0, Some(&D3D12_RANGE { Begin: 0, End: 0 })) };
            }
        }
        self.next = 0;
        self.open.clear();
        self.done.clear();
        self.resolved = 0;
        self.run = None;
        self.pipeline.clear();
        self.inline = 0;
    }
}

/// A timestamp query heap of [`SLOTS`] and a read-back buffer for them.
fn make() -> Option<(ID3D12QueryHeap, ID3D12Resource)> {
    let device = &crate::host::host()?.device;
    let mut heap: Option<ID3D12QueryHeap> = None;
    let mut back: Option<ID3D12Resource> = None;
    let readback = D3D12_HEAP_PROPERTIES {
        Type: D3D12_HEAP_TYPE_READBACK,
        ..Default::default()
    };
    let desc = D3D12_RESOURCE_DESC {
        Dimension: D3D12_RESOURCE_DIMENSION_BUFFER,
        Width: u64::from(SLOTS) * 8,
        Height: 1,
        DepthOrArraySize: 1,
        MipLevels: 1,
        SampleDesc: DXGI_SAMPLE_DESC {
            Count: 1,
            Quality: 0,
        },
        Layout: D3D12_TEXTURE_LAYOUT_ROW_MAJOR,
        ..Default::default()
    };
    // SAFETY: plain object creation.
    unsafe {
        device
            .CreateQueryHeap(
                &D3D12_QUERY_HEAP_DESC {
                    Type: D3D12_QUERY_HEAP_TYPE_TIMESTAMP,
                    Count: SLOTS,
                    NodeMask: 0,
                },
                &mut heap,
            )
            .ok()?;
        device
            .CreateCommittedResource(
                &readback,
                D3D12_HEAP_FLAG_NONE,
                &desc,
                D3D12_RESOURCE_STATE_COPY_DEST,
                None,
                &mut back,
            )
            .ok()?;
    }
    Some((heap?, back?))
}

/// The name of one of the title's events: UTF-16 text (metadata 0), ANSI text
/// (1), or PIX's encoded form (2: a header, a colour and the string's own
/// header, eight bytes each, then the string, ANSI or UTF-16 as that header's
/// bit 54 says).
pub(crate) fn name(metadata: u32, data: &[u8]) -> String {
    let text = match metadata {
        0 => utf16(data),
        1 => ansi(data),
        2 => pix(data),
        _ => String::new(),
    };
    if text.chars().filter(|c| c.is_alphanumeric()).count() >= 2 {
        text
    } else {
        format!("(an event of metadata {metadata}, {} bytes)", data.len())
    }
}

fn utf16(data: &[u8]) -> String {
    let units: Vec<u16> = data
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .take_while(|&u| u != 0)
        .take(96)
        .collect();
    String::from_utf16_lossy(&units)
}

fn ansi(data: &[u8]) -> String {
    data.iter()
        .take_while(|&&b| b != 0)
        .take(96)
        .map(|&b| {
            if b.is_ascii_graphic() || b == b' ' {
                b as char
            } else {
                '?'
            }
        })
        .collect()
}

fn pix(data: &[u8]) -> String {
    // The string's header is the third word, or the second with the colour in
    // the event's own header: tried in that order, the one whose text reads.
    for at in [16, 8] {
        if data.len() < at + 10 {
            continue;
        }
        let info = u64::from_le_bytes(data[at..at + 8].try_into().unwrap_or_default());
        let rest = &data[at + 8..];
        let text = if info >> 54 & 1 == 1 {
            ansi(rest)
        } else {
            utf16(rest)
        };
        if text.chars().filter(|c| c.is_alphanumeric()).count() >= 2 && !text.contains('?') {
            return text;
        }
    }
    String::new()
}

/// The frame line's: the costliest names since the last call, per frame.
pub(crate) fn line(frames: f64) {
    if !on() || frames <= 0.0 {
        return;
    }
    let Some(totals) = TOTALS.lock().unwrap_or_else(|e| e.into_inner()).take() else {
        return;
    };
    let Some(host) = crate::host::host() else {
        return;
    };
    // SAFETY: a plain query of our queue.
    let Ok(frequency) = (unsafe { host.direct_queue().GetTimestampFrequency() }) else {
        return;
    };
    let per_ms = frequency as f64 / 1000.0;
    let mut sums: Vec<(String, u64, u64)> = totals
        .into_iter()
        .map(|(name, (ticks, n))| (name, ticks, n))
        .collect();
    sums.sort_by_key(|a| std::cmp::Reverse(a.1));
    let shown: Vec<String> = sums
        .iter()
        .take(40)
        .map(|(name, ticks, n)| {
            format!(
                "{:.2} ms {:.1}x {name}",
                *ticks as f64 / per_ms / frames,
                *n as f64 / frames
            )
        })
        .collect();
    // By kind: the title's draws, its dispatches, our work in its lists, our lists, the rest.
    let mut kinds = [0u64; 5];
    for (name, ticks, _) in &sums {
        let k = if name.starts_with("draw ") {
            0
        } else if name.starts_with("dispatch ") {
            1
        } else if name.starts_with("ours: ") {
            2
        } else if name.starts_with("ours list: ") {
            3
        } else {
            4
        };
        kinds[k] += ticks;
    }
    let ms = |t: u64| t as f64 / per_ms / frames;
    tracing::info!(
        "the card's time per frame by kind (VICTORY_EVENT_TIMES): the title's draws {:.1} ms, its dispatches {:.1} ms, our work in its lists {:.1} ms, our own lists {:.1} ms, the rest {:.1} ms",
        ms(kinds[0]),
        ms(kinds[1]),
        ms(kinds[2]),
        ms(kinds[3]),
        ms(kinds[4])
    );
    tracing::info!(
        "the card's time per frame by run (VICTORY_EVENT_TIMES), costliest first: {}",
        shown.join(" | ")
    );
}

// Android's linker maps 4 KiB ELF segments into a prior reservation. A Darwin
// mapping may cover four of these pages. Never replace a neighbouring segment
// or a range outside the VM. Code is read by the interpreter, never executable.
use crate::errno::{last_linux, LINUX_EINVAL as INVALID, LINUX_ENOMEM as NOMEM};
use std::collections::BTreeMap;
use std::os::fd::RawFd;
const G: usize = 4096;
const H: usize = 16384;
const GAP: u8 = 0x80;
struct Region {
    base: usize,
    bytes: usize,
    pages: Vec<u8>,
    // Directly file-backed allocations cannot be replaced with private data.
    direct: bool,
}
impl Drop for Region {
    fn drop(&mut self) {
        unsafe {
            libc::munmap(self.base as *mut _, self.bytes);
        }
    }
}
fn round(n: usize, align: usize) -> Result<usize, i32> {
    n.checked_next_multiple_of(align).ok_or(NOMEM)
}
impl Region {
    fn covers(&self, pos: usize, n: usize) -> bool {
        pos >= self.base
            && pos
                .checked_add(n)
                .is_some_and(|e| e <= self.base + self.pages.len() * G)
    }
    fn apply(&self, start: usize, end: usize) -> Result<(), i32> {
        let mut i = start / 4;
        let limit = end.div_ceil(4);
        let protection = |k: usize| {
            self.pages[k * 4..((k + 1) * 4).min(self.pages.len())]
                .iter()
                .fold(0u8, |a, b| a | b)
                & 3
        };
        while i < limit {
            let p = protection(i);
            let from = i;
            i += 1;
            while i < limit && protection(i) == p {
                i += 1;
            }
            if unsafe { libc::mprotect((self.base + from * H) as *mut _, (i - from) * H, p as i32) } != 0 {
                return Err(last_linux());
            }
        }
        Ok(())
    }
    fn fill(&mut self, a: usize, len: usize, p: u8, fd: Option<RawFd>, off: u64) -> Result<(), i32> {
        let first = (a - self.base) / G;
        let end = first + len / G;
        if self.direct {
            return Err(INVALID);
        }
        let start_host = (a - self.base) / H * H;
        let end_host = round(a - self.base + len, H)?;
        if unsafe { libc::mprotect((self.base + start_host) as *mut _, end_host - start_host, 3) } != 0 {
            return Err(last_linux());
        }
        // Linux maps the tail of the last file page, including bytes beyond
        // the requested length. Short reads at EOF are followed by zeros.
        let mut done = 0;
        let mut error = None;
        if let Some(f) = fd {
            while done < len {
                let r = unsafe { libc::pread(f, (a + done) as *mut _, len - done, (off + done as u64) as _) };
                if r == 0 {
                    break;
                }
                if r < 0 {
                    let e = last_linux();
                    if e == libc::EINTR {
                        continue;
                    }
                    error = Some(e);
                    break;
                }
                done += r as usize;
            }
        }
        unsafe {
            (a as *mut u8).add(done).write_bytes(0, len - done);
        }
        self.pages[first..end].fill(if error.is_none() { p } else { GAP });
        self.apply(first, end)?;
        match error {
            Some(e) => Err(e),
            None => Ok(()),
        }
    }
}
#[derive(Default)]
pub struct Pages(BTreeMap<usize, Region>);
impl Pages {
    pub fn map(
        &mut self,
        a: u64,
        n: usize,
        prot: i32,
        flags: i32,
        fd: Option<RawFd>,
        off: u64,
    ) -> Result<u64, i32> {
        let pos = a as usize;
        if n == 0 || n > isize::MAX as usize || off > i64::MAX as u64 - n as u64 - G as u64 {
            return Err(INVALID);
        }
        let len = round(n, G)?;
        let bytes = round(len, H)?;
        let p = (prot & 3) as u8;
        let shared = flags & 1 != 0;
        if flags & 0x10_0010 != 0 {
            if pos % G != 0 || (shared && fd.is_some()) {
                return Err(INVALID);
            }
            let (_, r) = self.0.range_mut(..=pos).next_back().ok_or(NOMEM)?;
            if !r.covers(pos, len) {
                return Err(NOMEM);
            }
            if flags & 0x10_0000 != 0 {
                return Err(crate::errno::LINUX_EEXIST);
            }
            r.fill(pos, len, p, fd, off)?;
            return Ok(a);
        }
        // Direct MAP_SHARED keeps writeback semantics. Copy only private
        // mappings whose offsets cannot be expressed on this host.
        let direct = fd.is_some() && off % H as u64 == 0;
        if !direct && shared && fd.is_some() {
            return Err(INVALID);
        }
        let mode = if shared { libc::MAP_SHARED } else { libc::MAP_PRIVATE };
        let map = unsafe {
            libc::mmap(
                std::ptr::null_mut(),
                bytes,
                p as i32,
                mode | if direct { 0 } else { libc::MAP_ANON },
                if direct { fd.unwrap() } else { -1 },
                if direct { off as _ } else { 0 },
            )
        };
        if map == libc::MAP_FAILED {
            return Err(last_linux());
        }
        let base = map as usize;
        let mut reg = Region {
            base,
            bytes,
            pages: vec![p; len / G],
            direct,
        };
        if fd.is_some() && !direct {
            reg.fill(base, len, p, fd, off)?;
        }
        self.0.insert(base, reg);
        Ok(base as u64)
    }
    pub fn change(&mut self, a: u64, n: usize, prot: Option<i32>) {
        let pos = a as usize;
        if pos % G != 0 || n == 0 {
            return;
        }
        let Some(end) = pos.checked_add(n).and_then(|e| e.checked_next_multiple_of(G)) else {
            return;
        };
        let mut empty = vec![];
        let first = self.0.range(..=pos).next_back().map_or(pos, |(&a, _)| a);
        for (&base, r) in self.0.range_mut(first..end) {
            let lo = pos.saturating_sub(base) / G;
            let hi = ((end - base) / G).min(r.pages.len());
            if lo >= hi {
                continue;
            }
            let old = r.pages[lo..hi].to_vec();
            for v in &mut r.pages[lo..hi] {
                if *v != GAP {
                    *v = prot.map_or(GAP, |p| (p & 3) as u8);
                }
            }
            if prot.is_none() && r.pages.iter().all(|&v| v == GAP) {
                empty.push(base);
            } else if r.apply(lo, hi).is_err() {
                r.pages[lo..hi].copy_from_slice(&old);
                let _ = r.apply(lo, hi);
            }
        }
        for a in empty {
            self.0.remove(&a);
        }
    }
    pub fn sync(&self, a: u64, n: usize) {
        let pos = a as usize;
        if let Some((_, r)) = self.0.range(..=pos).next_back() {
            if r.direct && r.covers(pos, n) {
                let offset = (pos - r.base) % H;
                unsafe {
                    libc::msync((pos - offset) as *mut _, n + offset, libc::MS_SYNC);
                }
            }
        }
    }
}

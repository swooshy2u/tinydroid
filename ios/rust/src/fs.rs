//! Sandboxed POSIX filesystem for iOS implementing `tinydroid_core::vfs::Fs`.
//! - `/system`, `/apex`, `/vendor`, `/etc`, `/product`, `/odm`, `/linkerconfig` are read-only from `<sys_dir>`.
//! - `/data`, `/sdcard`, `/storage`, `/cache`, `/tmp` are read-write under `<data_dir>`.
//! - `mmap`/`mprotect` never request `PROT_EXEC` so iOS W^X code-signing stays happy in interpreter mode.

use crate::errno::{last_linux, LINUX_EBADF, LINUX_EINVAL, LINUX_ENOENT, LINUX_ENOMEM, LINUX_EROFS};
use std::collections::HashMap;
use std::ffi::CString;
use std::fs::{self, File, OpenOptions};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use tinydroid_core::vfs::*;

const RO_PREFIXES: &[&str] = &[
    "/system",
    "/apex",
    "/vendor",
    "/etc",
    "/product",
    "/odm",
    "/linkerconfig",
];

struct OpenFile {
    file: File,
    ro: bool,
    archive: bool,
}

pub struct IosFs {
    sys: PathBuf,
    data: PathBuf,
    binds: HashMap<String, PathBuf>,
    next_fd: u32,
    files: HashMap<u32, OpenFile>,
    pages: crate::pages::Pages,
    views: HashMap<usize, (usize, usize)>,
}

impl IosFs {
    pub fn new(sys: impl Into<PathBuf>, data: impl Into<PathBuf>) -> Self {
        let data = data.into();
        for rel in [
            "data/app",
            "data/cache",
            "data/data",
            "data/local/tmp",
            "data/system/apps",
            "storage/emulated/0/Download",
            "storage/emulated/0/Documents",
            "storage/emulated/0/Pictures",
            "storage/emulated/0/Music",
            "cache",
            "tmp",
        ] {
            let _ = fs::create_dir_all(data.join(rel));
        }
        Self {
            sys: sys.into(),
            data,
            binds: HashMap::new(),
            next_fd: 10,
            files: HashMap::new(),
            pages: Default::default(),
            views: Default::default(),
        }
    }

    #[allow(dead_code)]
    pub fn bind(&mut self, guest: &str, host: PathBuf) {
        self.binds.insert(norm(guest), host);
    }

    fn is_ro(guest: &str) -> bool {
        RO_PREFIXES
            .iter()
            .any(|p| guest == *p || guest.starts_with(&format!("{p}/")))
    }

    fn resolve(&self, path: &str) -> (PathBuf, bool) {
        let n = norm(path);
        if let Some(bound) = self.binds.get(&n) {
            return (bound.clone(), true);
        }
        let mapped = if n == "/sdcard" {
            "/storage/emulated/0".to_string()
        } else if let Some(rest) = n.strip_prefix("/sdcard/") {
            format!("/storage/emulated/0/{rest}")
        } else {
            n
        };
        let rel = mapped.trim_start_matches('/');
        if Self::is_ro(&mapped) {
            (self.sys.join(rel), true)
        } else {
            (self.data.join(rel), false)
        }
    }

    fn meta_to_stat(m: &fs::Metadata) -> Stat {
        let ft = m.file_type();
        let kind = if ft.is_dir() {
            S_DIR
        } else if ft.is_symlink() {
            S_LNK
        } else {
            S_REG
        };
        let perm = m.permissions().mode() & 0o7777;
        let mtime = m.mtime() * 1000 + (m.mtime_nsec() / 1_000_000);
        Stat {
            mode: kind | perm,
            size: m.len(),
            mtime,
            ino: m.ino(),
            nlink: m.nlink() as u32,
        }
    }

    fn get_fd(&self, h: u32) -> Result<RawFd, i32> {
        self.files.get(&h).map(|f| f.file.as_raw_fd()).ok_or(LINUX_EBADF)
    }
}

impl Fs for IosFs {
    fn open(&mut self, path: &str, flags: i32, mode: u32) -> Result<u32, i32> {
        let (host, ro) = self.resolve(path);
        let acc = flags & 3;
        let wants_write = acc == 1 || acc == 2 || (flags & (O_CREAT | O_TRUNC | O_APPEND)) != 0;
        if ro && wants_write {
            return Err(LINUX_EROFS);
        }
        let mut oo = OpenOptions::new();
        match acc {
            0 => {
                oo.read(true);
            }
            1 => {
                oo.write(true);
            }
            _ => {
                oo.read(true).write(true);
            }
        }
        if (flags & O_CREAT) != 0 {
            if let Some(parent) = host.parent() {
                let _ = fs::create_dir_all(parent);
            }
            if (flags & O_EXCL) != 0 {
                oo.create_new(true);
            } else {
                oo.create(true);
            }
        }
        if (flags & O_TRUNC) != 0 {
            oo.truncate(true);
        }
        if (flags & O_APPEND) != 0 {
            oo.append(true);
        }
        oo.mode(if mode == 0 { 0o644 } else { mode & 0o777 });
        let file = oo.open(&host).map_err(|_| last_linux())?;
        let h = self.next_fd;
        self.next_fd = self.next_fd.wrapping_add(1).max(10);
        self.files.insert(
            h,
            OpenFile {
                file,
                ro,
                archive: path.ends_with(".apk"),
            },
        );
        Ok(h)
    }

    fn close(&mut self, h: u32) {
        self.files.remove(&h);
    }

    fn read(&mut self, h: u32, off: u64, b: &mut [u8]) -> Result<usize, i32> {
        let fd = self.get_fd(h)?;
        let r = unsafe { libc::pread(fd, b.as_mut_ptr() as *mut _, b.len(), off as libc::off_t) };
        if r < 0 {
            Err(last_linux())
        } else {
            Ok(r as usize)
        }
    }

    fn write(&mut self, h: u32, off: u64, b: &[u8]) -> Result<usize, i32> {
        let f = self.files.get(&h).ok_or(LINUX_EBADF)?;
        if f.ro {
            return Err(LINUX_EROFS);
        }
        let fd = f.file.as_raw_fd();
        let r = unsafe { libc::pwrite(fd, b.as_ptr() as *const _, b.len(), off as libc::off_t) };
        if r < 0 {
            Err(last_linux())
        } else {
            Ok(r as usize)
        }
    }

    fn fstat(&mut self, h: u32) -> Result<Stat, i32> {
        let f = self.files.get(&h).ok_or(LINUX_EBADF)?;
        let m = f.file.metadata().map_err(|_| last_linux())?;
        Ok(Self::meta_to_stat(&m))
    }

    fn stat(&mut self, path: &str, follow: bool) -> Result<Stat, i32> {
        let n = norm(path);
        if n == "/" {
            return Ok(Stat {
                mode: S_DIR | 0o755,
                size: 0,
                mtime: 0,
                ino: 1,
                nlink: 2,
            });
        }
        let (host, _) = self.resolve(&n);
        let m = if follow {
            fs::metadata(&host)
        } else {
            fs::symlink_metadata(&host)
        }
        .map_err(|_| last_linux())?;
        Ok(Self::meta_to_stat(&m))
    }

    fn truncate(&mut self, h: u32, len: u64) -> Result<(), i32> {
        let f = self.files.get(&h).ok_or(LINUX_EBADF)?;
        if f.ro {
            return Err(LINUX_EROFS);
        }
        f.file.set_len(len).map_err(|_| last_linux())
    }

    fn list(&mut self, path: &str) -> Result<Vec<String>, i32> {
        let n = norm(path);
        if n == "/" {
            return Ok(vec![
                "system".into(),
                "apex".into(),
                "vendor".into(),
                "etc".into(),
                "data".into(),
                "sdcard".into(),
                "storage".into(),
                "cache".into(),
                "tmp".into(),
            ]);
        }
        let (host, _) = self.resolve(&n);
        let rd = fs::read_dir(&host).map_err(|_| last_linux())?;
        let mut out = Vec::new();
        for ent in rd.flatten() {
            if let Some(name) = ent.file_name().to_str() {
                out.push(name.to_string());
            }
        }
        out.sort();
        Ok(out)
    }

    fn mkdir(&mut self, path: &str) -> Result<(), i32> {
        let (host, ro) = self.resolve(path);
        if ro {
            return Err(LINUX_EROFS);
        }
        fs::create_dir(&host).map_err(|_| last_linux())
    }

    fn remove(&mut self, path: &str, dir: Option<bool>) -> Result<(), i32> {
        let (host, ro) = self.resolve(path);
        if ro {
            return Err(LINUX_EROFS);
        }
        let res = match dir {
            Some(true) => fs::remove_dir(&host),
            Some(false) => fs::remove_file(&host),
            None => {
                if host.is_dir() {
                    fs::remove_dir(&host)
                } else {
                    fs::remove_file(&host)
                }
            }
        };
        res.map_err(|_| last_linux())
    }

    fn rename(&mut self, a: &str, b: &str) -> Result<(), i32> {
        let (ha, ro_a) = self.resolve(a);
        let (hb, ro_b) = self.resolve(b);
        if ro_a || ro_b {
            return Err(LINUX_EROFS);
        }
        if let Some(parent) = hb.parent() {
            let _ = fs::create_dir_all(parent);
        }
        fs::rename(&ha, &hb).map_err(|_| last_linux())
    }

    fn set_mtime(&mut self, p: &str, ms: i64) -> Result<(), i32> {
        let (host, ro) = self.resolve(p);
        if ro {
            return Err(LINUX_EROFS);
        }
        let Ok(cpath) = CString::new(host.to_string_lossy().as_bytes()) else {
            return Err(LINUX_EINVAL);
        };
        let sec = ms / 1000;
        let usec = (ms % 1000) * 1000;
        let times = [
            libc::timeval {
                tv_sec: sec as _,
                tv_usec: usec as _,
            },
            libc::timeval {
                tv_sec: sec as _,
                tv_usec: usec as _,
            },
        ];
        if unsafe { libc::utimes(cpath.as_ptr(), times.as_ptr()) } < 0 {
            Err(last_linux())
        } else {
            Ok(())
        }
    }

    fn set_mode(&mut self, p: &str, mode: u32) -> Result<(), i32> {
        let (host, ro) = self.resolve(p);
        if ro {
            return Err(LINUX_EROFS);
        }
        fs::set_permissions(&host, fs::Permissions::from_mode(mode & 0o7777)).map_err(|_| last_linux())
    }

    fn readlink(&mut self, p: &str) -> Result<String, i32> {
        let (host, _) = self.resolve(p);
        let target = fs::read_link(&host).map_err(|_| last_linux())?;
        Ok(target.to_string_lossy().into_owned())
    }

    fn symlink(&mut self, to: &str, p: &str) -> Result<(), i32> {
        let (host, ro) = self.resolve(p);
        if ro {
            return Err(LINUX_EROFS);
        }
        if let Some(parent) = host.parent() {
            let _ = fs::create_dir_all(parent);
        }
        std::os::unix::fs::symlink(to, &host).map_err(|_| last_linux())
    }

    fn map(&mut self, h: u32, off: u64, len: usize, write: bool, shared: bool) -> Result<*mut u8, i32> {
        let fd = self.get_fd(h)?;
        let prot = libc::PROT_READ | if write { libc::PROT_WRITE } else { 0 };
        let flags = if shared && write {
            libc::MAP_SHARED
        } else {
            libc::MAP_PRIVATE
        };
        // Files::map_file hands out process-lifetime, read-only slices.
        // Reuse full immutable system files and APKs on VM restart. Replacing
        // an imported APK changes its inode and therefore its cache key.
        type Key = (u64, u64, i64, i64, usize);
        static WHOLE: std::sync::OnceLock<std::sync::Mutex<HashMap<Key, usize>>> = std::sync::OnceLock::new();
        let f = &self.files[&h];
        let cached = if (f.ro || f.archive) && shared && !write && off == 0 {
            let m = f.file.metadata().map_err(|_| last_linux())?;
            if m.len() == len as u64 && len > 0 {
                let key = (m.dev(), m.ino(), m.mtime(), m.mtime_nsec(), len);
                let cache = WHOLE.get_or_init(Default::default).lock().map_err(|_| LINUX_EINVAL)?;
                if let Some(&addr) = cache.get(&key) {
                    return Ok(addr as *mut u8);
                }
                Some((cache, key))
            } else {
                None
            }
        } else {
            None
        };
        // A zipped DEX entry or resource may start between Darwin pages.
        let delta = (off % 16384) as usize;
        let bytes = len.max(1).checked_add(delta).ok_or(LINUX_ENOMEM)?;
        let p = unsafe {
            libc::mmap(
                std::ptr::null_mut(),
                bytes,
                prot,
                flags,
                fd,
                (off - delta as u64) as libc::off_t,
            )
        };
        if p == libc::MAP_FAILED {
            return Err(last_linux());
        }
        let view = unsafe { p.cast::<u8>().add(delta) };
        if let Some((mut cache, key)) = cached {
            cache.insert(key, view as usize);
        } else {
            self.views.insert(view as usize, (p as usize, bytes));
        }
        Ok(view)
    }

    fn unmap(&mut self, p: *mut u8, _len: usize) {
        if let Some((addr, n)) = self.views.remove(&(p as usize)) {
            unsafe {
                libc::munmap(addr as *mut _, n);
            }
        }
    }

    fn mmap(&mut self, a: u64, n: usize, prot: i32, flags: i32, h: Option<u32>, off: u64) -> Result<u64, i32> {
        let fd = if flags & 0x20 == 0 {
            h.map(|k| self.get_fd(k)).transpose()?
        } else {
            None
        };
        self.pages.map(a, n, prot, flags, fd, off)
    }
    fn munmap(&mut self, a: u64, n: usize) {
        self.pages.change(a, n, None)
    }
    fn mprotect(&mut self, a: u64, n: usize, p: i32) {
        self.pages.change(a, n, Some(p))
    }
    fn msync(&mut self, a: u64, n: usize) {
        self.pages.sync(a, n)
    }

    fn fsync(&mut self, h: u32) {
        if let Some(f) = self.files.get(&h) {
            let _ = f.file.sync_data();
        }
    }
}

/// Maps a read-only file into memory as a `'static` slice for boot DEX loading.
pub fn map_readonly_static(path: &Path) -> Result<&'static [u8], String> {
    // Boot files are immutable and shared across all launches in the process.
    static DEX: std::sync::OnceLock<std::sync::Mutex<HashMap<PathBuf, &'static [u8]>>> =
        std::sync::OnceLock::new();
    let mut cache = DEX
        .get_or_init(Default::default)
        .lock()
        .map_err(|_| "boot cache unavailable".to_string())?;
    if let Some(bytes) = cache.get(path) {
        return Ok(*bytes);
    }

    let f = File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let len = f.metadata().map_err(|e| format!("{}: {e}", path.display()))?.len() as usize;
    if len == 0 {
        return Err(format!("{}: empty file", path.display()));
    }
    let p = unsafe {
        libc::mmap(
            std::ptr::null_mut(),
            len,
            libc::PROT_READ,
            libc::MAP_PRIVATE,
            f.as_raw_fd(),
            0,
        )
    };
    if p == libc::MAP_FAILED {
        return Err(format!("{}: mmap failed ({})", path.display(), last_linux()));
    }
    let bytes = unsafe { std::slice::from_raw_parts(p as *const u8, len) };
    cache.insert(path.to_owned(), bytes);
    Ok(bytes)
}

pub fn load_boot_dex(sys_dir: &Path) -> Result<Vec<(String, &'static [u8])>, String> {
    let fw = sys_dir.join("system/framework");
    let mut jars = Vec::new();
    let own = fw.join("tinydroid.dex");
    if !own.exists() {
        return Err(format!("Missing {}", own.display()));
    }
    jars.push((
        "/system/framework/tinydroid.jar".to_string(),
        map_readonly_static(&own)?,
    ));
    for i in 1.. {
        let name = if i == 1 {
            "classes.dex".to_string()
        } else {
            format!("classes{i}.dex")
        };
        let p = fw.join(&name);
        if !p.exists() {
            break;
        }
        jars.push(("/system/framework/framework.jar".to_string(), map_readonly_static(&p)?));
    }
    if jars.len() < 2 {
        return Err(format!("No framework classes.dex found in {}", fw.display()));
    }
    let apple = fw.join("apple.dex");
    if apple.is_file() {
        jars.push(("/system/framework/apple.jar".to_string(),map_readonly_static(&apple)?));
    }
    let _ = LINUX_ENOENT;
    Ok(jars)
}

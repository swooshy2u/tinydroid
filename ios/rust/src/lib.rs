//! C FFI bridge exposing Tinydroid's Android 11 runtime to Swift/UIKit on iOS.

mod devices;
mod errno;
mod fs;
mod net;
mod pages;

use fs::{load_boot_dex, IosFs};
use net::IosNet;
use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int, c_void};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::{Instant, SystemTime, UNIX_EPOCH};
use tinydroid_core::gfx::geom::IRect;
use tinydroid_core::machine::{Config, Event, Machine};
use tinydroid_core::vm::Host;

pub type FrameCallback =
    extern "C" fn(ctx: *mut c_void, rgba: *const u8, x: i32, y: i32, w: i32, h: i32, stride: usize, is_last: i32);

pub type AudioCallback = extern "C" fn(ctx: *mut c_void, pcm: *const i16, samples: usize);
pub type EventCallback = extern "C" fn(ctx: *mut c_void, kind: *const c_char, payload: *const c_char);
pub type LogCallback = extern "C" fn(ctx: *mut c_void, prio: i32, tag: *const c_char, msg: *const c_char);

#[repr(C)]
#[derive(Clone, Copy)]
pub struct TdCallbacks {
    pub ctx: *mut c_void,
    pub on_frame: Option<FrameCallback>,
    pub on_audio: Option<AudioCallback>,
    pub on_event: Option<EventCallback>,
    pub on_log: Option<LogCallback>,
}

// SAFETY: Swift synchronizes callback ctx across the dedicated engine thread.
unsafe impl Send for TdCallbacks {}

struct IosHost {
    t0: Instant,
    net: IosNet,
    cb: TdCallbacks,
    audio_on: Arc<AtomicBool>,
    log_level: i32,
    frame_limit: Arc<std::sync::atomic::AtomicU32>,
    presented: Option<Instant>,
}

impl IosHost {
    fn emit_event(&self, kind: &str, payload: &str) {
        if let Some(f) = self.cb.on_event {
            if let (Ok(k), Ok(p)) = (CString::new(kind), CString::new(payload)) {
                f(self.cb.ctx, k.as_ptr(), p.as_ptr());
            }
        }
    }
}

impl Host for IosHost {
    fn now(&self) -> u64 {
        self.t0.elapsed().as_nanos() as u64 + 1_000_000_000
    }

    fn wall_ms(&self) -> i64 {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| d.as_millis() as i64)
    }

    fn log(&mut self, prio: i32, tag: &str, msg: &str) {
        if prio < self.log_level || tag == "before" {
            return;
        }
        if let Some(f) = self.cb.on_log {
            if let (Ok(t), Ok(m)) = (CString::new(tag), CString::new(msg)) {
                f(self.cb.ctx, prio, t.as_ptr(), m.as_ptr());
            }
        }
    }

    fn random(&mut self, b: &mut [u8]) {
        #[cfg(target_vendor = "apple")]
        unsafe {
            extern "C" {
                fn arc4random_buf(buf: *mut c_void, nbytes: usize);
            }
            arc4random_buf(b.as_mut_ptr() as *mut c_void, b.len());
        }
        #[cfg(not(target_vendor = "apple"))]
        {
            use std::io::Read;
            if let Ok(mut f) = std::fs::File::open("/dev/urandom") {
                let _ = f.read_exact(b);
            }
        }
    }

    fn turned(&mut self, w: i32, h: i32) {
        self.emit_event("turned", &format!("{w} {h}"));
    }

    fn ready(&mut self) -> bool {
        let fps = self.frame_limit.load(Ordering::Relaxed);
        fps == 0
            || self
                .presented
                .is_none_or(|t| t.elapsed().as_nanos() >= (1_000_000_000 / fps) as u128)
    }

    fn show(&mut self, all: &IRect, part: &IRect, px: &[u8], stride: usize, more: bool) {
        if let Some(f) = self.cb.on_frame {
            let is_last = if part.b == all.b && !more { 1 } else { 0 };
            if is_last == 1 {
                self.presented = Some(Instant::now());
            }
            f(
                self.cb.ctx,
                px.as_ptr(),
                part.l,
                part.t,
                part.w(),
                part.h(),
                stride,
                is_last,
            );
        }
    }

    fn listening(&self) -> bool {
        self.audio_on.load(Ordering::Relaxed)
    }

    fn audio(&mut self, pcm: &[i16]) {
        if let Some(f) = self.cb.on_audio {
            f(self.cb.ctx, pcm.as_ptr(), pcm.len());
        }
    }

    fn resolve(&mut self, h: &str) -> Result<Vec<Vec<u8>>, i32> {
        self.net.resolve(h)
    }

    fn servers(&mut self) -> String {
        self.net.servers()
    }

    fn net_socket(&mut self, _family: i32, ty: i32) -> Result<i32, i32> {
        self.net.socket(ty)
    }

    fn net_connect(&mut self, h: i32, ip: &[u8], port: u16) -> Result<(), i32> {
        self.net.connect(h, ip, port)
    }

    fn net_send(&mut self, h: i32, b: &[u8], to: Option<(&[u8], u16)>) -> Result<usize, i32> {
        self.net.send(h, b, to)
    }

    fn net_recv(&mut self, h: i32, b: &mut [u8], peek: bool) -> Result<(usize, Option<(Vec<u8>, u16)>), i32> {
        self.net.recv(h, b, peek)
    }

    fn net_avail(&mut self, h: i32) -> usize {
        self.net.avail(h)
    }

    fn net_udp(&mut self, h: i32) -> bool {
        self.net.udp(h)
    }

    fn net_bind(&mut self, h: i32, ip: &[u8], port: u16) -> Result<(), i32> {
        self.net.bind(h, ip, port)
    }

    fn net_share(&mut self, h: i32) {
        self.net.share(h);
    }

    fn net_name(&mut self, h: i32, peer: bool) -> Option<(Vec<u8>, u16)> {
        self.net.name(h, peer)
    }

    fn net_shut(&mut self, h: i32, how: i32) {
        self.net.shut(h, how);
    }

    fn net_poll(&mut self, h: i32) -> u16 {
        self.net.poll(h)
    }

    fn net_error(&mut self, h: i32) -> i32 {
        self.net.error(h)
    }

    fn net_close(&mut self, h: i32) {
        self.net.close(h);
    }

    fn net_quiet(&mut self) -> u64 {
        self.net.quiet()
    }

    fn net_count(&mut self) -> [u64; 4] {
        self.net.count
    }
}

// Read only editor metadata. Never copy text or surrounding characters to the host.
fn editor_type(machine: &Machine) -> Option<u32> {
    let vm = &machine.vm;
    let name = b"Ltinydroid/Misc$Ime;";
    let cls = vm.find_loaded(name, tinydroid_core::dex::hash_bytes(name), 0)?;
    let editor = vm.find_field(cls, b"ei", Some(b"Landroid/view/inputmethod/EditorInfo;"))?;
    if !editor.is_static() { return None; }
    let obj = vm.static_get(editor) as u32;
    if obj == 0 { return None; }
    let field = vm.find_field(vm.heap.class_of(obj), b"inputType", Some(b"I"))?;
    if field.is_static() { return None; }
    Some(vm.load(obj, field.off(), field.ty()) as u32)
}

pub struct TdHandle {
    keyboard: bool,
    editor: Option<u32>,
    machine: Machine,
    frame_limit: Arc<std::sync::atomic::AtomicU32>,
    data_dir: PathBuf,
    cb: TdCallbacks,
    audio_on: Arc<AtomicBool>,
}

unsafe fn cstr_to_string(p: *const c_char) -> String {
    if p.is_null() {
        return String::new();
    }
    CStr::from_ptr(p).to_string_lossy().into_owned()
}

fn emit(cb: &TdCallbacks, kind: &str, payload: &str) {
    if let Some(f) = cb.on_event {
        if let (Ok(k), Ok(p)) = (CString::new(kind), CString::new(payload)) {
            f(cb.ctx, k.as_ptr(), p.as_ptr());
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_create(
    sys_dir: *const c_char,
    data_dir: *const c_char,
    width: i32,
    height: i32,
    dpi: i32,
    locale: *const c_char,
    tz: *const c_char,
    net_enabled: i32,
    callbacks: TdCallbacks,
    err_buf: *mut c_char,
    err_cap: usize,
) -> *mut TdHandle {
    let write_err = |msg: &str| {
        if !err_buf.is_null() && err_cap > 0 {
            let bytes = msg.as_bytes();
            let n = bytes.len().min(err_cap - 1);
            std::ptr::copy_nonoverlapping(bytes.as_ptr(), err_buf as *mut u8, n);
            *err_buf.add(n) = 0;
        }
    };

    let sys = PathBuf::from(cstr_to_string(sys_dir));
    let data = PathBuf::from(cstr_to_string(data_dir));
    let loc = cstr_to_string(locale);
    let zone = cstr_to_string(tz);

    let boot = match load_boot_dex(&sys) {
        Ok(b) => b,
        Err(e) => {
            write_err(&e);
            return std::ptr::null_mut();
        }
    };

    let audio_on = Arc::new(AtomicBool::new(false));
    let frame_limit = Arc::new(std::sync::atomic::AtomicU32::new(0));
    let host = IosHost {
        frame_limit: frame_limit.clone(),
        presented: None,
        t0: Instant::now(),
        net: IosNet::new(net_enabled != 0),
        cb: callbacks,
        audio_on: audio_on.clone(),
        log_level: 4,
    };
    let fs = IosFs::new(&sys, &data);

    let mut cfg = Config {
        w: width.max(320),
        h: height.max(480),
        dpi: dpi.max(160),
        cache: "/data/cache".into(),
        net: net_enabled != 0,
        ram_mb: 512,
        budget_mb: 120,
        ..Default::default()
    };
    let prefs_path = data.join("data/system/prefs");
    let prefs = std::fs::read_to_string(prefs_path).unwrap_or_default();
    let loc_str = if loc.is_empty() { "en-US".to_string() } else { loc };
    let tz_str = if zone.is_empty() { "UTC".to_string() } else { zone };
    cfg.here(loc_str, tz_str, None, &prefs);

    match Machine::new(Box::new(host), Box::new(fs), &boot, &cfg) {
        Ok(mut machine) => {
            if sys.join("system/framework/apple.dex").is_file() {
                devices::register(&mut machine.vm.nats);
            }
            Box::into_raw(Box::new(TdHandle {
            keyboard: false,
            editor: None,
            machine,
            frame_limit,
            data_dir: data,
            cb: callbacks,
            audio_on,
        }))},
        Err(e) => {
            write_err(&e);
            std::ptr::null_mut()
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_open(h: *mut TdHandle, apk_guest_path: *const c_char) -> c_int {
    let Some(td) = h.as_mut() else { return -1 };
    let path = cstr_to_string(apk_guest_path);
    match td.machine.open(&path) {
        Ok(()) => 0,
        Err(e) => {
            emit(&td.cb, "crash", &e);
            -2
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_step(h: *mut TdHandle, budget_ms: f64) -> f64 {
    let Some(td) = h.as_mut() else { return -1.0 };
    let ns = (budget_ms.max(0.5) * 1_000_000.0) as u64;
    let d = td.machine.step(ns);
    for ev in td.machine.events() {
        match ev {
            Event::Home => emit(&td.cb, "home", ""),
            Event::Open(s) => emit(&td.cb, "open", &s),
            Event::Keyboard(b) => {
                td.keyboard = b;
                td.editor = if b { editor_type(&td.machine) } else { None };
                if b { emit(&td.cb, "editor", &td.editor.unwrap_or(0).to_string()); }
                emit(&td.cb, "keyboard", if b { "1" } else { "0" });
            }
            Event::Drawn(s) => emit(&td.cb, "drawn", &s),
            Event::Idle(s) => emit(&td.cb, "idle", &s),
            Event::Crash(s) => emit(&td.cb, "crash", &s),
            Event::Other(s) => emit(&td.cb, "other", &s),
        }
    }
    // Focus can move between fields without a keyboard hide/show event.
    if td.keyboard {
        let kind = editor_type(&td.machine);
        if td.editor != kind {
            td.editor = kind;
            emit(&td.cb, "editor", &kind.unwrap_or(0).to_string());
        }
    }
    if td.machine.vm.exit_code.is_some() {
        return -1.0;
    }
    if d == u64::MAX {
        1000.0
    } else {
        (d as f64) / 1_000_000.0
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_touch(h: *mut TdHandle, action: i32, x: f32, y: f32) {
    if let Some(td) = h.as_mut() {
        td.machine.touch(action, x, y);
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_pointer(h: *mut TdHandle, slot: i32, action: i32, x: f32, y: f32) {
    let Some(td) = h.as_mut() else { return };
    if !(0..10).contains(&slot) || !(0..4).contains(&action) || !x.is_finite() || !y.is_finite() { return; }
    if slot == 0 {
        td.machine.touch(action, x, y);
        return;
    }
    // Wm.input uses meta as the persistent contact ID for keyless events.
    let vm = &mut td.machine.vm;
    let now = vm.host.now();
    vm.ext.fw.pulse.hand = now;
    tinydroid_core::fw::input::inject(vm, tinydroid_core::fw::os::InputEv {
        action, x, y, time: now as i64, key: 0, meta: 0x4000 + slot,
    });
}

#[no_mangle]
pub unsafe extern "C" fn td_turn(h: *mut TdHandle) {
    if let Some(td) = h.as_mut() { td.machine.turn(""); }
}

#[no_mangle]
pub unsafe extern "C" fn td_key(h: *mut TdHandle, action: i32, code: i32, meta: i32) {
    if let Some(td) = h.as_mut() {
        td.machine.key(action, code, meta);
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_text(h: *mut TdHandle, text: *const c_char) {
    if let Some(td) = h.as_mut() {
        let s = cstr_to_string(text);
        td.machine.text(&s);
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_compose(h: *mut TdHandle, text: *const c_char) {
    if let Some(td) = h.as_mut() {
        let s = cstr_to_string(text);
        td.machine.compose(&s);
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_set_audio(h: *mut TdHandle, enabled: i32) {
    if let Some(td) = h.as_mut() {
        td.audio_on.store(enabled != 0, Ordering::Relaxed);
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_import_apk(
    h: *mut TdHandle,
    host_apk_path: *const c_char,
    out_guest_path: *mut c_char,
    out_cap: usize,
) -> c_int {
    let Some(td) = h.as_mut() else { return -1 };
    let src = PathBuf::from(cstr_to_string(host_apk_path));
    let extension = src
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    let folder = match extension.as_str() {
        "apk" => "data/app",
        "apks" | "apkm" | "xapk" | "apk+" | "zip" => "data/app",
        _ => return -4,
    };
    let raw_name = src.file_stem().and_then(|s| s.to_str()).unwrap_or("app");
    let clean: String = raw_name
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '.' || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .take(60)
        .collect();
    // Distinguish names which collapse after replacing spaces or non-Latin characters.
    let filename = if clean != raw_name || clean.is_empty() {
        let id = raw_name.bytes().fold(0xcbf29ce484222325u64, |v, b| (v ^ b as u64).wrapping_mul(0x100000001b3));
        format!("app-{id:016x}.{extension}")
    } else {
        format!("{clean}.{extension}")
    };
    let dst_dir = td.data_dir.join(folder);
    if std::fs::create_dir_all(&dst_dir).is_err() {
        return -2;
    }
    let dst = dst_dir.join(&filename);
    if Path::new(&src) != Path::new(&dst) {
        let tmp = dst_dir.join(format!(".{filename}.{}.tmp", std::process::id()));
        let Ok(mut input) = std::fs::File::open(&src) else {
            return -3;
        };
        let Ok(mut output) = std::fs::File::create_new(&tmp) else {
            return -3;
        };
        if std::io::copy(&mut input, &mut output)
            .and_then(|_| std::fs::rename(&tmp, &dst))
            .is_err()
        {
            let _ = std::fs::remove_file(&tmp);
            return -3;
        }
    }
    let guest = format!("/{folder}/{filename}");
    if !out_guest_path.is_null() && out_cap > 0 {
        let bytes = guest.as_bytes();
        let n = bytes.len().min(out_cap - 1);
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), out_guest_path as *mut u8, n);
        *out_guest_path.add(n) = 0;
    }
    0
}

#[no_mangle]
pub unsafe extern "C" fn td_size(h: *mut TdHandle, out_w: *mut i32, out_h: *mut i32) {
    if let Some(td) = h.as_ref() {
        let (w, height) = td.machine.size();
        if !out_w.is_null() {
            *out_w = w;
        }
        if !out_h.is_null() {
            *out_h = height;
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_save(h: *mut TdHandle) {
    if let Some(td) = h.as_mut() {
        td.machine.vm.ext.files.fs.sync();
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_gc(h: *mut TdHandle) {
    if let Some(td) = h.as_mut() {
        td.machine.vm.gc(true);
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_destroy(h: *mut TdHandle) {
    if !h.is_null() {
        let mut td = Box::from_raw(h);
        td.machine.vm.ext.files.fs.sync();
    }
}

#[no_mangle]
pub unsafe extern "C" fn td_set_frame_limit(h: *mut TdHandle, fps: u32) {
    if let Some(td) = h.as_ref() {
        td.frame_limit.store(fps.min(120), Ordering::Relaxed);
    }
}

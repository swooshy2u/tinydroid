//! Non-blocking BSD socket networking for iOS/Darwin (and Linux for host checks).
//! Never blocks the Tinydroid VM thread; async DNS runs on background threads.

use crate::errno::{last_linux, to_linux, LINUX_EAGAIN, LINUX_ECONNREFUSED, LINUX_EINPROGRESS, LINUX_ENETUNREACH, LINUX_ENOTCONN};
use std::collections::{HashMap, VecDeque};
use std::net::ToSocketAddrs;
use std::os::fd::RawFd;
use std::sync::{Arc, Mutex};
use std::time::Instant;
use tinydroid_core::vfs::{here, v4, At, SELF};

type Addr = ([u8; 4], u16);

fn make_sockaddr(a: Addr) -> libc::sockaddr_in {
    let mut s: libc::sockaddr_in = unsafe { std::mem::zeroed() };
    s.sin_family = libc::AF_INET as _;
    s.sin_port = a.1.to_be();
    s.sin_addr.s_addr = u32::from_ne_bytes(a.0);
    #[cfg(target_vendor = "apple")]
    {
        s.sin_len = std::mem::size_of::<libc::sockaddr_in>() as u8;
    }
    s
}

fn from_sockaddr(a: &libc::sockaddr_in) -> Addr {
    (a.sin_addr.s_addr.to_ne_bytes(), u16::from_be(a.sin_port))
}

fn sys(r: isize) -> Result<usize, i32> {
    if r < 0 {
        Err(last_linux())
    } else {
        Ok(r as usize)
    }
}

fn open_socket(udp: bool) -> Result<RawFd, i32> {
    let ty = if udp { libc::SOCK_DGRAM } else { libc::SOCK_STREAM };
    let fd = sys(unsafe { libc::socket(libc::AF_INET, ty, 0) } as isize)? as RawFd;
    unsafe {
        let flags = libc::fcntl(fd, libc::F_GETFL, 0);
        if flags >= 0 {
            libc::fcntl(fd, libc::F_SETFL, flags | libc::O_NONBLOCK);
        }
        libc::fcntl(fd, libc::F_SETFD, libc::FD_CLOEXEC);
        let on: libc::c_int = 1;
        #[cfg(target_vendor = "apple")]
        {
            libc::setsockopt(
                fd,
                libc::SOL_SOCKET,
                libc::SO_NOSIGPIPE,
                &on as *const _ as *const _,
                std::mem::size_of::<libc::c_int>() as libc::socklen_t,
            );
        }
        if !udp {
            libc::setsockopt(
                fd,
                libc::IPPROTO_TCP,
                libc::TCP_NODELAY,
                &on as *const _ as *const _,
                std::mem::size_of::<libc::c_int>() as libc::socklen_t,
            );
        } else {
            libc::setsockopt(
                fd,
                libc::SOL_SOCKET,
                libc::SO_BROADCAST,
                &on as *const _ as *const _,
                std::mem::size_of::<libc::c_int>() as libc::socklen_t,
            );
        }
    }
    Ok(fd)
}

fn send_flags() -> libc::c_int {
    #[cfg(target_os = "linux")]
    {
        libc::MSG_NOSIGNAL
    }
    #[cfg(not(target_os = "linux"))]
    {
        0
    }
}

#[derive(PartialEq, Clone, Copy, Debug)]
enum St {
    New,
    Connecting,
    Open,
    Dead(i32),
}

struct SockEntry {
    fd: RawFd,
    udp: bool,
    st: St,
    to: Addr,
    at: Option<At>,
    share: bool,
    mail: VecDeque<(At, Vec<u8>)>,
}

const ROOM: usize = 212_992;

fn reverse_arpa(h: &str) -> Option<[u8; 4]> {
    let mut a = h.strip_suffix(".in-addr.arpa")?.parse::<std::net::Ipv4Addr>().ok()?.octets();
    a.reverse();
    Some(a)
}

fn resolve_sync(h: &str) -> Vec<Vec<u8>> {
    if let Some(ip) = reverse_arpa(h) {
        let a = make_sockaddr((ip, 0));
        let mut buf = [0u8; 256];
        let rc = unsafe {
            libc::getnameinfo(
                &a as *const _ as *const libc::sockaddr,
                std::mem::size_of_val(&a) as libc::socklen_t,
                buf.as_mut_ptr() as *mut libc::c_char,
                buf.len() as libc::socklen_t,
                std::ptr::null_mut(),
                0,
                libc::NI_NAMEREQD,
            )
        };
        if rc != 0 {
            return vec![];
        }
        return buf.split(|c| *c == 0).take(1).map(|n| n.to_vec()).collect();
    }
    (h, 0).to_socket_addrs().map_or(vec![], |iter| {
        iter.filter_map(|sa| match sa.ip() {
            std::net::IpAddr::V4(v4) => Some(v4.octets().to_vec()),
            std::net::IpAddr::V6(_) => None,
        })
        .collect()
    })
}

pub struct IosNet {
    pub on: bool,
    sockets: Vec<Option<SockEntry>>,
    dns: Arc<Mutex<HashMap<String, Option<Vec<Vec<u8>>>>>>,
    last_traffic: Option<Instant>,
    pub count: [u64; 4],
}

impl IosNet {
    pub fn new(on: bool) -> Self {
        Self {
            on,
            sockets: Vec::new(),
            dns: Arc::new(Mutex::new(HashMap::new())),
            last_traffic: None,
            count: [0; 4],
        }
    }

    fn busy(&mut self) {
        self.last_traffic = Some(Instant::now());
    }

    pub fn quiet(&self) -> u64 {
        self.last_traffic.map_or(1_000_000_000, |t| t.elapsed().as_nanos() as u64)
    }

    fn get(&mut self, h: i32) -> Result<&mut SockEntry, i32> {
        self.sockets.get_mut(h as usize).and_then(|s| s.as_mut()).ok_or(crate::errno::LINUX_EBADF)
    }

    pub fn resolve(&mut self, h: &str) -> Result<Vec<Vec<u8>>, i32> {
        if h == "localhost" {
            return Ok(vec![SELF.into()]);
        }
        if !self.on {
            return Err(2);
        }
        self.busy();
        let mut d = self.dns.lock().unwrap();
        match d.get(h) {
            Some(Some(v)) => {
                let res = v.clone();
                d.remove(h);
                if res.is_empty() { Err(2) } else { Ok(res) }
            }
            Some(None) => Err(LINUX_EAGAIN),
            None => {
                d.insert(h.to_string(), None);
                drop(d);
                let host = h.to_string();
                let map = self.dns.clone();
                std::thread::spawn(move || {
                    let ans = resolve_sync(&host);
                    map.lock().unwrap().insert(host, Some(ans));
                });
                Err(LINUX_EAGAIN)
            }
        }
    }

    pub fn servers(&mut self) -> String {
        if !self.on {
            return String::new();
        }
        "8.8.8.8,1.1.1.1".to_string()
    }

    pub fn socket(&mut self, ty: i32) -> Result<i32, i32> {
        let udp = (ty & 15) == 2;
        let fd = open_socket(udp)?;
        let entry = SockEntry {
            fd,
            udp,
            st: St::New,
            to: ([0; 4], 0),
            at: None,
            share: false,
            mail: VecDeque::new(),
        };
        let idx = self.sockets.iter().position(|x| x.is_none()).unwrap_or_else(|| {
            self.sockets.push(None);
            self.sockets.len() - 1
        });
        self.sockets[idx] = Some(entry);
        Ok(idx as i32)
    }

    fn advance_connect(s: &mut SockEntry) {
        if s.st != St::Connecting {
            return;
        }
        let mut p = libc::pollfd { fd: s.fd, events: libc::POLLOUT, revents: 0 };
        if unsafe { libc::poll(&mut p, 1, 0) } <= 0 {
            return;
        }
        let mut err: libc::c_int = 0;
        let mut len = std::mem::size_of::<libc::c_int>() as libc::socklen_t;
        unsafe {
            libc::getsockopt(s.fd, libc::SOL_SOCKET, libc::SO_ERROR, &mut err as *mut _ as *mut _, &mut len);
        }
        s.st = if err == 0 { St::Open } else { St::Dead(to_linux(err)) };
    }

    pub fn connect(&mut self, h: i32, ip: &[u8], port: u16) -> Result<(), i32> {
        if ip.is_empty() {
            let s = self.get(h)?;
            if s.udp {
                s.st = St::New;
            }
            return Ok(());
        }
        let ip = v4(ip).ok_or(LINUX_ENETUNREACH)?;
        if here(ip) {
            let s = self.get(h)?;
            if !s.udp {
                return Err(LINUX_ECONNREFUSED);
            }
            s.to = (ip, port);
            s.st = St::Open;
            return Ok(());
        }
        if !self.on {
            return Err(LINUX_ENETUNREACH);
        }
        self.busy();
        let s = self.get(h)?;
        if s.udp {
            s.to = (ip, port);
            s.st = St::Open;
            return Ok(());
        }
        if s.st == St::New {
            s.to = (ip, port);
            let sa = make_sockaddr((ip, port));
            match sys(unsafe {
                libc::connect(s.fd, &sa as *const _ as *const libc::sockaddr, std::mem::size_of_val(&sa) as libc::socklen_t)
            } as isize)
            {
                Ok(_) => s.st = St::Open,
                Err(LINUX_EINPROGRESS) => s.st = St::Connecting,
                Err(e) => {
                    s.st = St::Dead(e);
                    return Err(e);
                }
            }
        }
        Self::advance_connect(s);
        match s.st {
            St::Open => Ok(()),
            St::Dead(e) => Err(e),
            _ => Err(LINUX_EINPROGRESS),
        }
    }

    pub fn send(&mut self, h: i32, b: &[u8], to: Option<(&[u8], u16)>) -> Result<usize, i32> {
        if !self.on {
            return Err(LINUX_ENETUNREACH);
        }
        self.busy();
        let n = {
            let s = self.get(h)?;
            Self::advance_connect(s);
            if s.udp {
                let target = match to {
                    Some((ip, port)) => (v4(ip).ok_or(LINUX_ENETUNREACH)?, port),
                    None if s.st == St::Open => s.to,
                    None => return Err(LINUX_ENOTCONN),
                };
                if here(target.0) {
                    b.len()
                } else {
                    let sa = make_sockaddr(target);
                    sys(unsafe {
                        libc::sendto(
                            s.fd,
                            b.as_ptr() as *const _,
                            b.len(),
                            send_flags(),
                            &sa as *const _ as *const libc::sockaddr,
                            std::mem::size_of_val(&sa) as libc::socklen_t,
                        )
                    })?
                }
            } else {
                match s.st {
                    St::Open => sys(unsafe { libc::send(s.fd, b.as_ptr() as *const _, b.len(), send_flags()) })?,
                    St::Connecting => return Err(LINUX_EAGAIN),
                    St::Dead(e) => return Err(e),
                    St::New => return Err(LINUX_ENOTCONN),
                }
            }
        };
        self.count[2] += n as u64;
        self.count[3] += n.div_ceil(1400) as u64;
        Ok(n)
    }

    pub fn recv(&mut self, h: i32, b: &mut [u8], peek: bool) -> Result<(usize, Option<(Vec<u8>, u16)>), i32> {
        self.busy();
        let (n, from) = {
            let s = self.get(h)?;
            Self::advance_connect(s);
            if let Some((from, data)) = if peek { s.mail.front().cloned() } else { s.mail.pop_front() } {
                let n = data.len().min(b.len());
                b[..n].copy_from_slice(&data[..n]);
                (n, Some((from.0.to_vec(), from.1)))
            } else {
                if !s.udp {
                    match s.st {
                        St::Connecting => return Err(LINUX_EAGAIN),
                        St::Dead(e) => return Err(e),
                        St::New => return Err(LINUX_ENOTCONN),
                        St::Open => {}
                    }
                }
                let mut sa = make_sockaddr(([0; 4], 0));
                let mut slen = std::mem::size_of_val(&sa) as libc::socklen_t;
                let flags = if peek { libc::MSG_PEEK } else { 0 };
                let n = sys(unsafe {
                    libc::recvfrom(
                        s.fd,
                        b.as_mut_ptr() as *mut _,
                        b.len(),
                        flags,
                        &mut sa as *mut _ as *mut libc::sockaddr,
                        &mut slen,
                    )
                })?;
                let from = if s.udp {
                    let a = from_sockaddr(&sa);
                    Some((a.0.to_vec(), a.1))
                } else {
                    None
                };
                (n, from)
            }
        };
        if !peek {
            self.count[0] += n as u64;
            self.count[1] += n.div_ceil(1400) as u64;
        }
        Ok((n, from))
    }

    pub fn avail(&mut self, h: i32) -> usize {
        let Ok(s) = self.get(h) else { return 0 };
        if let Some((_, d)) = s.mail.front() {
            return d.len();
        }
        let mut n: libc::c_int = 0;
        unsafe { libc::ioctl(s.fd, libc::FIONREAD, &mut n) };
        n.max(0) as usize
    }

    pub fn udp(&mut self, h: i32) -> bool {
        self.get(h).is_ok_and(|s| s.udp)
    }

    pub fn bind(&mut self, h: i32, ip: &[u8], port: u16) -> Result<(), i32> {
        let ip = v4(ip).unwrap_or([0; 4]);
        let s = self.get(h)?;
        s.at = Some((ip, port));
        let _ = ROOM;
        Ok(())
    }

    pub fn share(&mut self, h: i32) {
        if let Ok(s) = self.get(h) {
            s.share = true;
        }
    }

    pub fn name(&mut self, h: i32, peer: bool) -> Option<(Vec<u8>, u16)> {
        let s = self.get(h).ok()?;
        if peer {
            return (s.st == St::Open).then(|| (s.to.0.to_vec(), s.to.1));
        }
        if let Some(at) = s.at {
            return Some((at.0.to_vec(), at.1));
        }
        let mut sa = make_sockaddr(([0; 4], 0));
        let mut slen = std::mem::size_of_val(&sa) as libc::socklen_t;
        if unsafe { libc::getsockname(s.fd, &mut sa as *mut _ as *mut libc::sockaddr, &mut slen) } == 0 {
            let a = from_sockaddr(&sa);
            Some((a.0.to_vec(), a.1))
        } else {
            None
        }
    }

    pub fn shut(&mut self, h: i32, how: i32) {
        if let Ok(s) = self.get(h) {
            unsafe { libc::shutdown(s.fd, how) };
        }
    }

    pub fn poll(&mut self, h: i32) -> u16 {
        let Ok(s) = self.get(h) else { return 0 };
        Self::advance_connect(s);
        if !s.mail.is_empty() {
            return (libc::POLLIN | libc::POLLOUT) as u16;
        }
        let mut p = libc::pollfd {
            fd: s.fd,
            events: libc::POLLIN | libc::POLLOUT,
            revents: 0,
        };
        unsafe { libc::poll(&mut p, 1, 0) };
        p.revents as u16
    }

    pub fn error(&mut self, h: i32) -> i32 {
        let Ok(s) = self.get(h) else { return LINUX_ECONNREFUSED };
        Self::advance_connect(s);
        match s.st {
            St::Dead(e) => e,
            _ => {
                let mut err: libc::c_int = 0;
                let mut len = std::mem::size_of::<libc::c_int>() as libc::socklen_t;
                unsafe {
                    libc::getsockopt(s.fd, libc::SOL_SOCKET, libc::SO_ERROR, &mut err as *mut _ as *mut _, &mut len);
                }
                if err == 0 { 0 } else { to_linux(err) }
            }
        }
    }

    pub fn close(&mut self, h: i32) {
        if let Some(slot) = self.sockets.get_mut(h as usize) {
            if let Some(s) = slot.take() {
                unsafe { libc::close(s.fd) };
            }
        }
    }
}

impl Drop for IosNet {
    fn drop(&mut self) {
        for slot in &mut self.sockets {
            if let Some(s) = slot.take() {
                unsafe { libc::close(s.fd) };
            }
        }
    }
}

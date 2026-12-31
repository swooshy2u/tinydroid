//! Translates host (Darwin/iOS or Linux) errno values to Linux/Android errno numbers
//! expected by tinydroid-core.

pub const LINUX_EPERM: i32 = 1;
pub const LINUX_ENOENT: i32 = 2;
pub const LINUX_EIO: i32 = 5;
pub const LINUX_ENXIO: i32 = 6;
pub const LINUX_EBADF: i32 = 9;
pub const LINUX_EAGAIN: i32 = 11;
pub const LINUX_ENOMEM: i32 = 12;
pub const LINUX_EACCES: i32 = 13;
pub const LINUX_EEXIST: i32 = 17;
pub const LINUX_EXDEV: i32 = 18;
pub const LINUX_ENOTDIR: i32 = 20;
pub const LINUX_EISDIR: i32 = 21;
pub const LINUX_EINVAL: i32 = 22;
pub const LINUX_ENOSPC: i32 = 28;
pub const LINUX_ESPIPE: i32 = 29;
pub const LINUX_EROFS: i32 = 30;
pub const LINUX_EPIPE: i32 = 32;
pub const LINUX_ENOSYS: i32 = 38;
pub const LINUX_ENOTEMPTY: i32 = 39;
pub const LINUX_ELOOP: i32 = 40;
pub const LINUX_ENETUNREACH: i32 = 101;
pub const LINUX_ECONNRESET: i32 = 104;
pub const LINUX_ENOTCONN: i32 = 107;
pub const LINUX_ETIMEDOUT: i32 = 110;
pub const LINUX_ECONNREFUSED: i32 = 111;
pub const LINUX_EINPROGRESS: i32 = 115;

pub fn to_linux(e: i32) -> i32 {
    match e {
        libc::EPERM => LINUX_EPERM,
        libc::ENOENT => LINUX_ENOENT,
        libc::EIO => LINUX_EIO,
        libc::ENXIO => LINUX_ENXIO,
        libc::EBADF => LINUX_EBADF,
        libc::EAGAIN => LINUX_EAGAIN,
        #[allow(unreachable_patterns)]
        libc::EWOULDBLOCK => LINUX_EAGAIN,
        libc::ENOMEM => LINUX_ENOMEM,
        libc::EACCES => LINUX_EACCES,
        libc::EEXIST => LINUX_EEXIST,
        libc::EXDEV => LINUX_EXDEV,
        libc::ENOTDIR => LINUX_ENOTDIR,
        libc::EISDIR => LINUX_EISDIR,
        libc::EINVAL => LINUX_EINVAL,
        libc::ENOSPC => LINUX_ENOSPC,
        libc::ESPIPE => LINUX_ESPIPE,
        libc::EROFS => LINUX_EROFS,
        libc::EPIPE => LINUX_EPIPE,
        libc::ENOSYS => LINUX_ENOSYS,
        libc::ENOTEMPTY => LINUX_ENOTEMPTY,
        libc::ELOOP => LINUX_ELOOP,
        libc::ENETUNREACH => LINUX_ENETUNREACH,
        libc::ECONNRESET => LINUX_ECONNRESET,
        libc::ENOTCONN => LINUX_ENOTCONN,
        libc::ETIMEDOUT => LINUX_ETIMEDOUT,
        libc::ECONNREFUSED => LINUX_ECONNREFUSED,
        libc::EINPROGRESS => LINUX_EINPROGRESS,
        other => other,
    }
}

pub fn last_linux() -> i32 {
    let raw = std::io::Error::last_os_error().raw_os_error().unwrap_or(libc::EIO);
    to_linux(raw)
}

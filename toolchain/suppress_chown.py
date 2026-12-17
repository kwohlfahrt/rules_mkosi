"""Run a command with `chown` and friends turned into no-ops.

The sandbox maps a single user, so changing the owner of a file to anyone else
fails with EINVAL. Install a seccomp filter that reports success without doing
anything instead, like `mkosi-sandbox --suppress-chown`. The filter is inherited
by all child processes.
"""

import ctypes
import os
import sys

# From seccomp.h. SCMP_ACT_ERRNO(0) skips the syscall and returns 0.
SCMP_ACT_ALLOW = 0x7FFF0000
SCMP_ACT_ERRNO_0 = 0x00050000


def check(ret: int, what: str) -> None:
    # libseccomp returns a negative errno
    if ret < 0:
        raise OSError(-ret, f"{what}: {os.strerror(-ret)}")


def suppress_chown() -> None:
    lib = ctypes.CDLL("libseccomp.so.2")
    lib.seccomp_init.argtypes = (ctypes.c_uint32,)
    lib.seccomp_init.restype = ctypes.c_void_p
    lib.seccomp_syscall_resolve_name.argtypes = (ctypes.c_char_p,)
    lib.seccomp_rule_add.argtypes = (
        ctypes.c_void_p,
        ctypes.c_uint32,
        ctypes.c_int,
        ctypes.c_uint,
    )
    lib.seccomp_load.argtypes = (ctypes.c_void_p,)

    ctx = lib.seccomp_init(SCMP_ACT_ALLOW)
    if not ctx:
        raise RuntimeError("seccomp_init failed")

    for name in ("chown", "lchown", "fchown", "fchownat"):
        syscall = lib.seccomp_syscall_resolve_name(name.encode())
        # Negative if it doesn't exist here: aarch64 has no `chown` or `lchown`
        if syscall >= 0:
            check(lib.seccomp_rule_add(ctx, SCMP_ACT_ERRNO_0, syscall, 0), name)

    check(lib.seccomp_load(ctx), "seccomp_load")


if __name__ == "__main__":
    suppress_chown()
    os.execvp(sys.argv[1], sys.argv[1:])

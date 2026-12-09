#!/usr/bin/python3

import argparse
import contextlib
import http.server
import socketserver
from functools import partial
from pathlib import Path
from tempfile import TemporaryDirectory

@contextlib.contextmanager
def setup(shasums: Path, directory: Path):
    with TemporaryDirectory() as t:
        t = Path(t)
        with (t / "SHA256SUMS").open("w") as f:
            for line in shasums.read_text().strip().split("\n"):
                shasum, path = line.split(maxsplit=1)
                path = Path(path.strip())
                (t / path.name).symlink_to((directory / path).absolute())
                f.write(f"{shasum} *{path.name}\n")
        yield t


# `HTTPServer` assumes a (host, port) address, so build on the socket server
class UnixHTTPServer(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


class Handler(http.server.SimpleHTTPRequestHandler):
    def address_string(self):
        # A Unix socket has no client address to log
        if isinstance(self.client_address, str):
            return "unix"
        return super().address_string()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--address", default="localhost")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument(
        "--socket", type=Path,
        help="Serve on this Unix socket, instead of --address and --port",
    )
    parser.add_argument("directory", type=Path)
    parser.add_argument("shasums", type=Path)
    args = parser.parse_args()

    with setup(args.shasums, args.directory) as t:
        handler = partial(Handler, directory=t)
        if args.socket is not None:
            server = UnixHTTPServer(str(args.socket), handler)
        else:
            server = http.server.ThreadingHTTPServer((args.address, args.port), handler)
        with server as s:
            with contextlib.suppress(KeyboardInterrupt):
                s.serve_forever()

if __name__ == "__main__":
    main()

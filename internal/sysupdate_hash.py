#!/usr/bin/python3

import argparse
import hashlib
from pathlib import Path, PurePath

def _digest(p: Path):
    with p.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--partitions", type=str, nargs="+", action="append")
    parser.add_argument("--uki", type=str, nargs=2, action="append")
    parser.add_argument("--extension", type=str, nargs=2, action="append")
    parser.add_argument("--bundle", type=str, nargs=2, action="append")
    args = parser.parse_args()

    with args.out.open("w") as f:
        for dirname, *partitions in args.partitions or []:
            dirname = PurePath(dirname)
            for partition in map(Path, partitions):
                f.write(f"{_digest(partition)} *{dirname / partition.name}\n")

        for filename, uki in args.uki or []:
            uki = Path(uki)
            f.write(f"{_digest(uki)} *{filename}\n")

        for filename, extension in args.extension or []:
            extension = Path(extension)
            f.write(f"{_digest(extension)} *{filename}\n")

        for filename, bundle in args.bundle or []:
            bundle = Path(bundle)
            f.write(f"{_digest(bundle)} *{filename}\n")


if __name__ == "__main__":
    main()

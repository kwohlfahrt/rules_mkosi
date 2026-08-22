#!/usr/bin/bash

set -eu
# An unmatched glob (e.g. usr/lib/modules/* on a kernel-less root) should
# iterate zero times, not once with the literal pattern
shopt -s nullglob

ARGS=()
EXTRAS=()
MODULES=()
FIRMWARES=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --out) OUT=$2; shift;;
        --release) RELEASE=$2; shift;;
        --extra) EXTRAS+=("$2"); shift;;
        --module) MODULES+=("$2"); shift;;
        --firmware) FIRMWARES+=("$2"); shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
ROOT="${ARGS[0]}"

root=$(mktemp -d)
tar -xf "$ROOT" -C "$root"

mkdir -p "$root"/usr/local/lib/tmpfiles.d
echo "f /etc/security/namespace.conf - - - -" > "$root"/usr/local/lib/tmpfiles.d/user.conf
echo "f /etc/authselect/authselect.conf - - - - local" >> "$root"/usr/local/lib/tmpfiles.d/user.conf

mkdir -p "$root"/usr/lib/credstore/
echo "us" > "$root"/usr/lib/credstore/firstboot.keymap
echo "UTC" > "$root"/usr/lib/credstore/firstboot.timezone

systemd-firstboot --root="$root" --force --timezone=UTC --keymap=us

for extra in "${EXTRAS[@]}"; do
    tar -xf "$extra" -C "$root"
done

declare -A module_fw=()

for modules_dir in "$root"/usr/lib/modules/*; do
    # Refresh modules.dep so modules added by the extras overlays participate
    chroot "$root" depmod "$(basename "$modules_dir")"

    declare -A keep=()
    while IFS=: read -r mod mod_deps; do
        for pattern in "${MODULES[@]}"; do
            # shellcheck disable=SC2053  # unquoted RHS: glob matching intended
            if [[ $mod == $pattern ]]; then
                keep[$mod]=1
                for dep in $mod_deps; do
                    keep[$dep]=1
                done
                break
            fi
        done
    done < "$modules_dir"/modules.dep

    if [[ ${#keep[@]} -gt 0 ]]; then
        while IFS= read -r fw; do
            # Declarations name the uncompressed file; on disk it may be compressed
            module_fw[$fw]=1
            module_fw[$fw.xz]=1
            module_fw[$fw.zst]=1
        done < <(printf '%s\0' "${!keep[@]}" |
            sed -z "s#^#$modules_dir/#" |
            xargs -0 modinfo -F firmware)
    fi

    while IFS= read -r -d '' rel; do
        [[ -v keep[$rel] ]] || rm "$modules_dir/$rel"
    done < <(find "$modules_dir" -name '*.ko*' -type f -printf '%P\0')
    find "$modules_dir" -type d -empty -delete

    chroot "$root" depmod "$(basename "$modules_dir")"
done

fw_dir="$root"/usr/lib/firmware
if [[ -d $fw_dir ]]; then
    mapfile -d '' -t fw_files < <(find "$fw_dir" \( -type f -o -type l \) -printf '%P\0')

    declare -A fw_keep=()
    for rel in "${fw_files[@]}"; do
        kept=
        if [[ -v module_fw[$rel] ]]; then
            kept=1
        else
            for pattern in "${FIRMWARES[@]}"; do
                # shellcheck disable=SC2053  # unquoted RHS: glob matching intended
                if [[ $rel == $pattern ]]; then kept=1; break; fi
            done
        fi
        [[ -n $kept ]] || continue

        fw_keep[$rel]=1
        if [[ -L $fw_dir/$rel ]]; then
            fw_keep[$(realpath --relative-to="$fw_dir" "$fw_dir/$rel")]=1
        fi
    done

    for rel in "${fw_files[@]}"; do
        [[ -v fw_keep[$rel] ]] || rm "$fw_dir/$rel"
    done
    find "$fw_dir" -type d -empty -delete
fi

tar -cf "$OUT" -C "$root" .
cp "$root"/usr/lib/os-release "$RELEASE"

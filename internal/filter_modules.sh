#!/usr/bin/bash

set -eu
shopt -s nullglob

module_strip() {
    local path=$1
    path=${path%.xz}
    path=${path%.zst}
    path=${path%.gz}
    path=${path%.ko}
    echo "$path"
}

firmware_strip() {
    local path=$1
    path=${path%.xz}
    path=${path%.zst}
    echo "$path"
}

ARGS=()
MODULES=()
FIRMWARES=()
while [[ $# -gt 0 ]]; do
    case $1 in
        --module) MODULES+=("$2"); shift;;
        --firmware) FIRMWARES+=("$2"); shift;;
        -*) echo "Unknown option $1" >&2; exit 1;;
        *) ARGS+=("$1");;
    esac
    shift
done

if [[ ${#ARGS[@]} -gt 1 ]]; then echo "Unknown arguments:" "${ARGS[@]}" >&2; exit 1; fi
ROOT="${ARGS[0]}"

declare -A module_fw=()

for modules_dir in "$ROOT"/usr/lib/modules/*; do
    # Refresh modules.dep so modules added by the extras overlays participate
    depmod -b "$ROOT" "$(basename "$modules_dir")"

    declare -A keep=()
    while IFS=: read -r mod mod_deps; do
        base=$(module_strip "$mod")
        for pattern in "${MODULES[@]}"; do
            # shellcheck disable=SC2053  # unquoted RHS: glob matching intended
            if [[ "$base" == $pattern ]]; then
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
            module_fw[$fw]=1
        done < <(printf '%s\0' "${!keep[@]}" |
            sed -z "s#^#$modules_dir/#" |
            xargs -0 modinfo -F firmware)
    fi

    while IFS= read -r -d '' rel; do
        [[ -v keep[$rel] ]] || rm "$modules_dir/$rel"
    done < <(find "$modules_dir" -name '*.ko*' -type f -printf '%P\0')
    find "$modules_dir" -type d -empty -delete

    depmod -b "$ROOT" "$(basename "$modules_dir")"
done

fw_dir="$ROOT"/usr/lib/firmware
if [[ -d $fw_dir ]]; then
    mapfile -d '' -t fw_files < <(find "$fw_dir" \( -type f -o -type l \) -printf '%P\0')

    declare -A fw_keep=()
    for rel in "${fw_files[@]}"; do
        kept=
        base="$(firmware_strip "$rel")"
        if [[ -v module_fw[$base] ]]; then
            kept=1
        else
            for pattern in "${FIRMWARES[@]}"; do
                # shellcheck disable=SC2053  # unquoted RHS: glob matching intended
                if [[ "$base" == $pattern ]]; then
                    kept=1
                    break
                fi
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

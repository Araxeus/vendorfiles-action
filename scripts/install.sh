#!/usr/bin/env bash
# Puts the vendor binary for this runner on PATH.
set -euo pipefail

repository=https://github.com/Araxeus/vendorfiles-rs
version=${INPUT_VERSION:-latest}

if [[ $version == latest ]]; then
    # The redirect names the tag and costs no API quota.
    tag=$(curl -fsSIo /dev/null -w '%{redirect_url}' "$repository/releases/latest")
    tag=${tag##*/}
else
    tag=v${version#v}
fi
if [[ -z $tag || $tag == latest ]]; then
    echo "::error::Could not find the latest vendorfiles release"
    exit 1
fi

case "$RUNNER_OS-$RUNNER_ARCH" in
    Linux-X64) os=linux ext=tar.gz bin=vendor ;;
    macOS-ARM64) os=macos ext=tar.gz bin=vendor ;;
    Windows-X64) os=windows ext=zip bin=vendor.exe ;;
    *)
        echo "::error::vendorfiles has no release for $RUNNER_OS on $RUNNER_ARCH. Use ubuntu-latest, macos-latest or windows-latest."
        exit 1
        ;;
esac

folder="${RUNNER_TOOL_CACHE:-$RUNNER_TEMP}/vendorfiles/${tag#v}"
if [[ ! -x $folder/$bin ]]; then
    mkdir -p "$folder"
    archive="$RUNNER_TEMP/vendor.$ext"
    curl -fsSL "$repository/releases/download/$tag/vendor_${tag}_$os.$ext" -o "$archive"
    if [[ $os == windows ]]; then
        # Git Bash's tar can't read zip files, and Windows' own tar can.
        "$SYSTEMROOT/System32/tar.exe" -xf "$(cygpath -w "$archive")" -C "$(cygpath -w "$folder")" "$bin"
    else
        tar -xzf "$archive" -C "$folder" "$bin"
    fi
    rm -f "$archive"
fi

echo "$folder" >>"$GITHUB_PATH"
"$folder/$bin" --version

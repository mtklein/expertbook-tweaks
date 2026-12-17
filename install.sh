#!/bin/bash
set -euo pipefail
R="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WHOLE_DIRS=(.config/quickshell)

product=$(</sys/class/dmi/id/product_name)
host=
for d in "$R"/hosts/*/; do
  [[ $product == $(<"$d/product") ]] && host=$(basename "$d")
done
[[ -n $host ]] || { echo "no hosts/*/product matches '$product'" >&2; exit 1; }
H=$R/hosts/$host

link() {
  local src="$1/$2" dst="$HOME/$2"
  [[ -L $dst && $(readlink "$dst") == "$src" ]] && return
  mkdir -p "$(dirname "$dst")"
  if [[ -e $dst && ! -L $dst ]]; then
    mv "$dst" "$dst.pre-expertbook-tweaks.$(date +%s)"
    echo "backed up existing $dst"
  fi
  ln -s "$src" "$dst.new-link"
  mv -T "$dst.new-link" "$dst"
  echo "linked $dst"
}

place() {
  local unit=${2##*/} l
  if [[ $2 == .config/systemd/user/* && -e /etc/systemd/user/$unit ]]; then
    for l in ~/.config/systemd/user/"$unit" ~/.config/systemd/user/*.wants/"$unit"; do
      [[ -L $l ]] && rm "$l" && echo "left to NixOS: $l"
    done
    return 0
  fi
  link "$1" "$2"
}
mkdir -p ~/.local/bin ~/.local/share ~/.config
find ~/.local/bin ~/.local/share ~/.config -maxdepth 5 -xtype l -lname "$R/*" -delete
for root in "$R/common/home" "$H/home"; do
  [[ -d $root ]] || continue
  skip=()
  for d in "${WHOLE_DIRS[@]}"; do
    [[ -d $root/$d ]] && link "$root" "$d"
    skip+=(-path "./$d" -prune -o)
  done
  (cd "$root" && find . "${skip[@]}" -type f -print) | while read -r f; do place "$root" "${f#./}"; done
done

for f in en_GB-semaine-medium.onnx en_GB-semaine-medium.onnx.json; do
  [[ -s ~/piper/voices/$f ]] ||
    curl -fsSL --create-dirs -o ~/piper/voices/"$f" "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_GB/semaine/medium/$f"
done
[[ -s ~/piper/voices/en_GB-semaine-medium.timings.onnx ]] ||
  /etc/expertbook/piper-venv/bin/python -m piper.patch_voice_with_alignment --output ~/piper/voices/en_GB-semaine-medium.timings.onnx ~/piper/voices/en_GB-semaine-medium.onnx
"$R/tools/claude-settings"

if [[ ! -e $R/geforcenow-hdr/sdl/lib/libSDL2-2.0.so.0 ]] && sdk=$(flatpak info --user --show-sdk com.nvidia.geforcenow 2>/dev/null); then
  flatpak install --user --noninteractive -y flathub "${sdk%%/*}//${sdk##*/}"
  "$R/geforcenow-hdr/build-sdl" >/dev/null
fi

[[ -x $H/setup ]] && "$H/setup"

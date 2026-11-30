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

make -s -C "$R/geforcenow-hdr"
if [[ ! -e $R/geforcenow-hdr/sdl/lib/libSDL2-2.0.so.0 ]] && flatpak info com.nvidia.geforcenow &>/dev/null; then
  flatpak install --user --noninteractive -y flathub org.freedesktop.Sdk//24.08
  "$R/geforcenow-hdr/build-sdl" >/dev/null
fi
[[ -x $H/setup ]] && "$H/setup" "$R" build
mkdir -p ~/.local/bin ~/.local/share ~/.config
find ~/.local/bin ~/.local/share ~/.config -maxdepth 5 -xtype l -lname "$R/*" -delete
for root in "$R/common/home" "$H/home"; do
  [[ -d $root ]] || continue
  skip=()
  for d in "${WHOLE_DIRS[@]}"; do
    [[ -d $root/$d ]] && link "$root" "$d"
    skip+=(-path "./$d" -prune -o)
  done
  (cd "$root" && find . "${skip[@]}" -type f -print) | while read -r f; do link "$root" "${f#./}"; done
done

if [[ ! -x ~/piper/venv/bin/piper ]]; then
  python3 -m venv ~/piper/venv
  ~/piper/venv/bin/pip install --quiet piper-tts
fi
for f in en_GB-semaine-medium.onnx en_GB-semaine-medium.onnx.json; do
  [[ -s ~/piper/voices/$f ]] ||
    curl -fsSL --create-dirs -o ~/piper/voices/"$f" "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_GB/semaine/medium/$f"
done
"$R/tools/claude-settings"

systemctl --user daemon-reload
systemctl --user enable --now hypridle.service shell.service screen-audio.service
[[ -x $H/setup ]] && "$H/setup" "$R" enable

if [[ ${1:-} == --system ]]; then
  share="$R/common/system/usr/local/share/expertbook-tweaks"
  wallpaper() {
    [[ -f $share/$1 ]] && return
    local original
    original=$(mktemp --suffix=.jpg)
    curl -fsSL -o "$original" "https://media.512pixels.net/downloads/macos-wallpapers-6k/$2-6k.jpg" &&
      "$R/tools/wallpaper-rebuild" "$original" "$original.ppm" >/dev/null &&
      magick "$original.ppm" -depth 16 -resize "$3^" -gravity center -extent "$3" -attenuate 0.004 +noise Uniform -depth 8 "$share/$1"
    rm -f "$original" "$original.ppm"
  }
  wallpaper wallpaper.png 10-4 2880x1800
  wallpaper wallpaper-second.png 10-3 5120x2880
  pkexec "$R/install-system" "$R" "$H"
fi

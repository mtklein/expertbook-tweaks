{ pkgs, repo, host }:

let
  skipUnits = [ "getty@tty1.service.d" ];
in
{
  deep-wallpaper = pkgs.stdenv.mkDerivation {
    pname = "deep-wallpaper";
    version = "1";
    src = repo + "/wallpaper";
    nativeBuildInputs = with pkgs; [ pkg-config wayland-scanner ];
    buildInputs = with pkgs; [ wayland wayland-protocols wlr-protocols libGL ];
    buildPhase = ''
      p=$(pkg-config --variable=pkgdatadir wayland-protocols)
      l=$(pkg-config --variable=pkgdatadir wlr-protocols)
      wayland-scanner client-header $p/stable/viewporter/viewporter.xml viewporter-client-protocol.h
      wayland-scanner private-code $p/stable/viewporter/viewporter.xml viewporter-protocol.c
      wayland-scanner client-header $l/unstable/wlr-layer-shell-unstable-v1.xml wlr-layer-shell-unstable-v1-client-protocol.h
      wayland-scanner private-code $l/unstable/wlr-layer-shell-unstable-v1.xml wlr-layer-shell-unstable-v1-protocol.c
      wayland-scanner private-code $p/stable/xdg-shell/xdg-shell.xml xdg-shell-protocol.c
      $CC -O2 -Wall -o deep-wallpaper deep-wallpaper.c viewporter-protocol.c wlr-layer-shell-unstable-v1-protocol.c xdg-shell-protocol.c \
        $(pkg-config --cflags --libs wayland-client wayland-egl egl glesv2) -lm
    '';
    installPhase = "install -Dm755 deep-wallpaper $out/bin/deep-wallpaper";
  };

  system-files = pkgs.runCommand "expertbook-system-files" { } ''
    for root in ${repo + "/common/system"} ${repo + "/hosts/${host}/system"}; do
      [ -d "$root" ] || continue
      if [ -d "$root/etc/systemd/system" ]; then
        mkdir -p $out/lib/systemd/system
        for f in "$root"/etc/systemd/system/*; do
          case "$(basename "$f")" in ${pkgs.lib.concatStringsSep "|" skipUnits}) continue ;; esac
          cp -r "$f" $out/lib/systemd/system/
        done
      fi
      if [ -d "$root/etc/systemd/user" ]; then
        mkdir -p $out/lib/systemd/user
        cp -r "$root"/etc/systemd/user/* $out/lib/systemd/user/
      fi
      for d in rules.d hwdb.d; do
        if [ -d "$root/etc/udev/$d" ]; then
          mkdir -p $out/lib/udev/$d
          cp -r "$root"/etc/udev/$d/* $out/lib/udev/$d/
        fi
      done
      if [ -d "$root/usr/share" ]; then
        mkdir -p $out/share
        cp -r "$root"/usr/share/* $out/share/
      fi
    done
    chmod -R u+w $out
    if [ -f $out/share/plymouth/themes/expertbook/expertbook.plymouth ]; then
      sed -i "s|/usr/share/plymouth/themes|$out/share/plymouth/themes|g" $out/share/plymouth/themes/expertbook/expertbook.plymouth
    fi
  '';
}

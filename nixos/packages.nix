{ pkgs, repo, host }:

let
  dirs = sub: map (dir: "${dir}") (pkgs.lib.filter builtins.pathExists [ (repo + "/common/${sub}") (repo + "/hosts/${host}/${sub}") ]);
in
rec {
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

  clock-bridge = pkgs.stdenv.mkDerivation {
    pname = "clock-bridge";
    version = "1";
    src = repo + "/bridge";
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.pipewire ];
    buildPhase = "$CC -O2 -Wall -o clock-bridge clock-bridge.c $(pkg-config --cflags --libs libpipewire-0.3) -lm";
    installPhase = "install -Dm755 clock-bridge $out/bin/clock-bridge";
  };

  claude-desktop = pkgs.stdenv.mkDerivation rec {
    pname = "claude-desktop";
    version = "19.39161.4";
    src = pkgs.fetchurl {
      url = "https://downloads.claude.ai/claude-desktop/apt/stable/pool/main/c/claude-desktop/claude-desktop_${version}_amd64.deb";
      sha256 = "ddd61c133cdafbc7b025a6ef030efe71c2fc99fb78bab394f346dba8a4a686a5";
    };
    nativeBuildInputs = with pkgs; [ dpkg makeWrapper ];
    unpackPhase = "dpkg-deb --fsys-tarfile $src | tar -x --no-same-owner --no-same-permissions";
    dontBuild = true;
    dontFixup = true;
    libraries = pkgs.lib.makeLibraryPath (with pkgs; [
      gtk3 glib nss nspr libnotify at-spi2-core at-spi2-atk atk libdrm libgbm mesa libsecret libuuid
      alsa-lib cups expat dbus pango cairo gdk-pixbuf libxkbcommon systemd pipewire libpulseaudio wayland
      libGL vulkan-loader fontconfig freetype zlib krb5 libappindicator-gtk3 stdenv.cc.cc.lib
      libx11 libxcomposite libxdamage libxext libxfixes libxrandr libxcb libxtst libxi libxcursor libxrender libxscrnsaver libxshmfence libxkbfile
    ]);
    installPhase = ''
      mkdir -p $out/bin
      cp -r usr/lib usr/share $out/
      makeWrapper $out/lib/claude-desktop/claude-desktop $out/bin/claude-desktop \
        --prefix NIX_LD_LIBRARY_PATH : "$libraries" \
        --add-flags "--ozone-platform-hint=auto --enable-features=WaylandWpColorManagerV1 --password-store=gnome-libsecret"
    '';
  };

  shot = pkgs.stdenv.mkDerivation {
    pname = "shot";
    version = "1";
    src = repo + "/capture";
    nativeBuildInputs = with pkgs; [ pkg-config wayland-scanner ];
    buildInputs = with pkgs; [ wayland zlib ];
    buildPhase = ''
      wayland-scanner client-header wlr-screencopy-unstable-v1.xml wlr-screencopy-unstable-v1-client-protocol.h
      wayland-scanner private-code wlr-screencopy-unstable-v1.xml wlr-screencopy-unstable-v1-protocol.c
      $CC -O2 -Wall -I. -o shot shot.c wlr-screencopy-unstable-v1-protocol.c $(pkg-config --cflags --libs wayland-client zlib)
    '';
    installPhase = "install -Dm755 shot $out/bin/shot";
  };

  white-point-ctm = pkgs.stdenv.mkDerivation {
    pname = "white-point-ctm";
    version = "1";
    src = repo + "/ctm";
    nativeBuildInputs = with pkgs; [ pkg-config wayland-scanner ];
    buildInputs = with pkgs; [ wayland hyprland-protocols ];
    buildPhase = ''
      sed 's/<description>/<description summary="see text">/' \
        $(pkg-config --variable=pkgdatadir hyprland-protocols)/protocols/hyprland-ctm-control-v1.xml > ctm.xml
      wayland-scanner client-header ctm.xml hyprland-ctm-control-v1-client-protocol.h
      wayland-scanner private-code ctm.xml hyprland-ctm-control-v1-protocol.c
      $CC -O2 -Wall -o white-point-ctm white-point-ctm.c hyprland-ctm-control-v1-protocol.c $(pkg-config --cflags --libs wayland-client)
    '';
    installPhase = "install -Dm755 white-point-ctm $out/bin/white-point-ctm";
  };

  aec-longtail = pkgs.stdenv.mkDerivation {
    pname = "aec-longtail";
    version = "1";
    src = repo + "/echo";
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = with pkgs; [ pipewire webrtc-audio-processing_1 speexdsp ];
    buildPhase = "$CXX -O2 -Wall -std=c++17 -shared -fPIC -o libspa-aec-longtail.so aec-longtail.cpp $(pkg-config --cflags --libs libspa-0.2 webrtc-audio-processing-1 speexdsp)";
    installPhase = "install -Dm755 libspa-aec-longtail.so $out/lib/spa-0.2/aec/libspa-aec-longtail.so";
  };

  gfn-redirect = pkgs.stdenv.mkDerivation {
    pname = "gfn-redirect";
    version = "1";
    src = repo + "/geforcenow-hdr/redirect.c";
    dontUnpack = true;
    hardeningDisable = [ "fortify" "stackprotector" ];
    buildPhase = "$CC -O2 -Wall -Wextra -shared -fPIC -o redirect.so $src";
    installPhase = "install -Dm755 redirect.so $out/lib/redirect.so";
  };

  touchpad-bpf = pkgs.stdenv.mkDerivation {
    pname = "touchpad-bpf";
    version = "1";
    src = repo + "/touchpad-bpf";
    nativeBuildInputs = with pkgs; [ llvmPackages.clang-unwrapped bpftools ];
    buildPhase = ''
      bpftool btf dump file ${pkgs.linuxPackages_latest.kernel.dev}/vmlinux format c > vmlinux.h
      clang -O2 -g -Wall -Wno-missing-declarations -target bpf -D__TARGET_ARCH_x86 -I. -I${pkgs.libbpf}/include \
        -c 0010-expertbook__touchpad-stray-taps.bpf.c -o 0010-expertbook__touchpad-stray-taps.bpf.o
    '';
    installPhase = "install -Dm644 0010-expertbook__touchpad-stray-taps.bpf.o $out/lib/firmware/hid/bpf/0010-expertbook__touchpad-stray-taps.bpf.o";
  };

  fingerprint-storage = pkgs.runCommand "fingerprint-storage" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
    makeWrapper ${pkgs.python3.withPackages (p: [ p.pygobject3 ])}/bin/python3 $out/bin/fingerprint-storage \
      --add-flags ${repo + "/hosts/expertbook/fingerprint-storage.py"} \
      --set GI_TYPELIB_PATH ${pkgs.lib.makeSearchPath "lib/girepository-1.0" (with pkgs; [ libfprint glib.out gobject-introspection gusb.out json-glib ])}
  '';

  fprintd-prompts = pkgs.runCommand "fprintd-prompts" { nativeBuildInputs = [ pkgs.gettext ]; } ''
    mkdir -p $out/share/locale/en/LC_MESSAGES
    msgfmt -o $out/share/locale/en/LC_MESSAGES/fprintd.mo ${repo + "/fingerprint-prompts.po"}
  '';

  udev-hid-bpf = pkgs.rustPlatform.buildRustPackage rec {
    pname = "udev-hid-bpf";
    version = "2.3.0-20260703";
    src = pkgs.fetchFromGitLab {
      domain = "gitlab.freedesktop.org";
      owner = "libevdev";
      repo = "udev-hid-bpf";
      rev = version;
      hash = "sha256-MfAiOCOE2UeS0MGyWgwJ2GW3qO2fo6TPrB9W1MT0NWQ=";
    };
    cargoHash = "sha256-Jje8326ESCBI/vnyv6HIKu7R2hfG7uE0d/orx15yQ/Q=";
    nativeBuildInputs = with pkgs; [ pkg-config llvmPackages.clang-unwrapped bpftools ];
    buildInputs = with pkgs; [ libbpf elfutils zlib udev ];
    doCheck = false;
  };

  ish-firmware = pkgs.stdenv.mkDerivation {
    pname = "asus-b9406-ish-firmware";
    version = "5.8.1.7783";
    src = pkgs.fetchurl {
      url = "https://dlcdnets.asus.com/pub/ASUS/Commercial_NB/Image/Driver/Chipset/48695/SensorHub_CC_Intel_Z_V5.8.62.0_48695.exe";
      sha256 = "ae21b72de686cb29c9f184cfe60680ff52728bacfaeb1e2ead3fbffd792224b3";
    };
    nativeBuildInputs = [ pkgs._7zz ];
    dontUnpack = true;
    buildPhase = ''
      dd if=$src of=payload.7z iflag=skip_bytes,count_bytes skip=4283536 count=1059104 status=none
      7zz x -y -oextracted payload.7z >/dev/null
      image=$(find extracted -type f -name AsusSign_ishS_SI_B9406CAA_5.8.1.7783.bin -print -quit)
      echo "3f5c273dd625eaff9ef2fba95600563e14c1d7d357fa10b7de8c2dc5de3b7e51  $image" | sha256sum -c
      cp "$image" image.bin
    '';
    installPhase = "install -Dm644 image.bin $out/lib/firmware/intel/ish/ish_ptl_59b8d9f2_6f5619d0.bin";
  };

  parakeet = pkgs.fetchzip {
    name = "parakeet-tdt-0.6b-v2-int8";
    url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8.tar.bz2";
    postFetch = "rm -r $out/test_wavs";
    hash = "sha256-WNT/C6gENYQ60S5VS1hL2zjYl2rlDEvFP3k0zsV9C9Q=";
  };

  parakeet-npu = pkgs.runCommand "parakeet-tdt-0.6b-v2-onnx" { } (pkgs.lib.concatStrings (pkgs.lib.mapAttrsToList
    (name: hash: ''
      install -Dm644 ${pkgs.fetchurl {
        inherit name hash;
        url = "https://huggingface.co/istupakov/parakeet-tdt-0.6b-v2-onnx/resolve/109a6cdeeff6c99d6d0e487ae24cffdef58c3d84/${name}";
      }} $out/${name}
    '')
    {
      "nemo128.onnx" = "sha256-qf3hSG6/zAjzKNda1GEMZ4Nf6ljHO6V+Mgmm9s8Bnp8=";
      "encoder-model.onnx" = "sha256-OYe80oF12CnRKIiplqhOj2Kg43TZ/9ZAZiwVFa3GedM=";
      "encoder-model.onnx.data" = "sha256-TatzYtSHTYWWUEWx5BstYd0swPslZxp/az3Ee/EgzEE=";
      "decoder_joint-model.onnx" = "sha256-y7UqB71wq1tn+EOdSzzYcEsYRntEMLysta2r4VS40ZE=";
      "vocab.txt" = "sha256-7BgrcN1CETr/bFNyx1ysWMlSRD6yIyL1e71/U5d9SX0=";
    }));

  silero-vad = pkgs.fetchurl {
    url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx";
    hash = "sha256-niRJ4Qh0ltjUyrqQfyPgvT942R+lUkebucI6wJy7H9Y=";
  };

  speaker-model = pkgs.fetchurl {
    url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx";
    hash = "sha256-zixds/ssQ48dWN41V3yVG8J+oNQe90lo3kpIChpZ45s=";
  };

  audio-tagging = pkgs.fetchzip {
    url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/audio-tagging-models/sherpa-onnx-ced-tiny-audio-tagging-2024-04-19.tar.bz2";
    hash = "sha256-x0VU4wlUVWYBtmgCD2jJxvStNXwC4DKpnAqYb4NyQs4=";
  };

  smart-turn = pkgs.fetchurl {
    url = "https://huggingface.co/pipecat-ai/smart-turn-v3/resolve/f766f81d3cfdf7737ac64aad813d91bbfd56bf93/smart-turn-v3.2-cpu.onnx";
    hash = "sha256-K7AmMWsUpmBIanWxczzT+6uML9AxTcmve+SfjMqWfk8=";
  };

  libexec = pkgs.runCommand "expertbook-libexec" { buildInputs = [ pkgs.python3 pkgs.bash ]; } ''
    mkdir -p $out
    for dir in ${toString (dirs "libexec")}; do
      cp $dir/* $out/
    done
    chmod -R u+w,a+x $out
    patchShebangs $out
  '';

  system-files = pkgs.runCommand "expertbook-system-files" { } ''
    mkdir -p $out/lib/systemd/system $out/lib/systemd/user $out/lib/udev
    for dir in ${toString (dirs "units/system")}; do cp -r --no-preserve=mode $dir/. $out/lib/systemd/system/; done
    for dir in ${toString (dirs "units/user")}; do cp -r --no-preserve=mode $dir/. $out/lib/systemd/user/; done
    for dir in ${toString (dirs "udev")}; do cp -r --no-preserve=mode $dir/. $out/lib/udev/; done
    chmod -R u+w $out
    theme=$out/share/plymouth/themes/expertbook
    mkdir -p $theme
    cp ${repo + "/common/plymouth"}/* $theme/
    chmod -R u+w $theme
    substituteInPlace $theme/expertbook.plymouth --replace-fail @theme@ $theme
    mkdir -p $out/share/polkit-1/actions
    cat >$out/share/polkit-1/actions/org.expertbook.root-grant.policy <<POLICY
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN" "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
      <action id="org.expertbook.root-grant">
        <description>Root access for a turn</description>
        <message>Give this session root access until its turn ends</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">${libexec}/root-grant</annotate>
      </action>
    </policyconfig>
    POLICY
  '';
}

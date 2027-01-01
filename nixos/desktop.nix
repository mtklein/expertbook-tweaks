{ config, lib, pkgs, repo, ours, ... }:

{
  imports = [ ./files.nix ];

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "root" "@wheel" ];
    auto-optimise-store = true;
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  nixpkgs.config.allowUnfree = true;
  documentation.doc.enable = false;
  system.autoUpgrade = {
    enable = true;
    flake = "'git+file:///home/mtklein/expertbook-tweaks?ref=master&dir=nixos#${config.networking.hostName}'";
    upgrade = false;
    flags = [ "--override-input" "nixpkgs" "github:NixOS/nixpkgs/nixos-26.11" "--no-write-lock-file" ];
  };
  systemd.services.nixos-upgrade = {
    preStart = ''
      until ${pkgs.getent}/bin/getent hosts api.github.com >/dev/null; do ${pkgs.coreutils}/bin/sleep 5; done
      ${pkgs.util-linux}/bin/runuser -u mtklein -- ${pkgs.coreutils}/bin/env HOME=/home/mtklein \
        PATH=${lib.makeBinPath (with pkgs; [ git gnupg python3 openssh coreutils ])} \
        ${pkgs.python3}/bin/python3 /home/mtklein/.local/bin/claude-desktop-update || true
    '';
    startLimitBurst = 3;
    startLimitIntervalSec = 6 * 60 * 60;
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "10min";
      ExecStopPost = "-${pkgs.systemd}/bin/systemctl --user -M mtklein@ restart --no-block health-check.service";
    };
  };
  systemd.services.NetworkManager.stopIfChanged = false;
  programs.git = {
    enable = true;
    config.safe.directory = [ "/home/mtklein/expertbook-tweaks" "/home/mtklein/expertbook-tweaks/.git" ];
  };

  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 10;
  };
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.timeout = 2;
  boot.consoleLogLevel = 0;
  boot.kernelParams = [ "quiet" "rd.udev.log_level=0" "systemd.show_status=false" "vt.global_cursor_default=0" "zswap.enabled=0" ];
  boot.kernelModules = [ "uinput" ];
  hardware.enableRedistributableFirmware = true;

  time.timeZone = null;
  i18n.defaultLocale = "en_US.UTF-8";

  users.groups.mtklein.gid = 1000;
  users.users.mtklein = {
    isNormalUser = true;
    uid = 1000;
    group = "mtklein";
    extraGroups = [ "wheel" "networkmanager" "video" "audio" "input" "render" ];
    hashedPasswordFile = "/etc/nixos-secrets/mtklein.hash";
    openssh.authorizedKeys.keyFiles = [ ./authorized_keys ];
  };

  environment.etc = {
    "expertbook/pam/password".text = ''
      auth required ${pkgs.linux-pam}/lib/security/pam_unix.so nullok
      account required ${pkgs.linux-pam}/lib/security/pam_unix.so
    '';
    "expertbook/pam/fingerprint" = lib.mkIf config.services.fprintd.enable {
      text = ''
        auth required ${config.services.fprintd.package}/lib/security/pam_fprintd.so
        account required ${pkgs.linux-pam}/lib/security/pam_unix.so
      '';
    };
    "expertbook/piper-venv".source = pkgs.python3.withPackages (p: [ (p.toPythonModule pkgs.piper-tts) ]);
    "expertbook/gfn-redirect.so".source = "${ours.gfn-redirect}/lib/redirect.so";
    "expertbook/gfn-decode-size".source = ours.gfn-decode-size;
    "expertbook/claude-tray.png".source = "${ours.claude-desktop}/lib/claude-desktop/resources/TrayIconLinux-Dark.png";
    "expertbook/silero_vad.onnx".source = ours.silero-vad;
    "expertbook/call-quiet-env".source = pkgs.python3.withPackages (p: [ p.sherpa-onnx p.numpy ]);
    "expertbook/hyprland-plugins/flight.so".source =
      let hyprland = config.programs.hyprland.package; in
      "${hyprland.stdenv.mkDerivation {
        pname = "hyprland-flight";
        version = "1";
        src = repo + "/hyprland-plugins/flight";
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = [ hyprland pkgs.lua5_5 ] ++ hyprland.buildInputs;
        buildPhase = "$CXX -shared -fPIC -O2 -std=c++26 -Wall -Wno-unused -o flight.so flight.cpp $(pkg-config --cflags hyprland lua)";
        installPhase = "install -Dm755 flight.so $out/lib/flight.so";
      }}/lib/flight.so";
  };
  systemd.user.services = {
    hypridle.environment.PATH = lib.mkForce null;
    flatpak-update = {
      description = "Update Flatpak apps";
      startLimitBurst = 3;
      startLimitIntervalSec = 6 * 60 * 60;
      serviceConfig = {
        Type = "oneshot";
        ExecStartPre = "${pkgs.networkmanager}/bin/nm-online -q -t 120";
        ExecStart = "${pkgs.flatpak}/bin/flatpak update --user --noninteractive --assumeyes";
        Restart = "on-failure";
        RestartSec = "10min";
        ExecStopPost = "-${pkgs.systemd}/bin/systemctl --user restart --no-block health-check.service";
      };
    };
  };

  services.envfs = {
    enable = true;
    extraFallbackPathCommands = ''
      for f in ${config.system.path}/bin/*; do
        [ -e "$out/$(basename "$f")" ] || ln -s "$f" "$out/"
      done
    '';
  };
  programs.nix-ld.enable = true;

  services.getty.autologinUser = "mtklein";
  services.getty.extraArgs = [ "--noclear" "--noissue" "--skip-login" ];
  programs.hyprland = {
    enable = true;
    withUWSM = true;
    package = (pkgs.hyprland.override {
      aquamarine = pkgs.aquamarine.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ (repo + "/aquamarine-patched/01-hdr-metadata-with-every-modeset.patch") ];
      });
    }).overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ (map (f: repo + "/hyprland-patched/${f}")
        (lib.filter (lib.hasSuffix ".patch") (lib.attrNames (builtins.readDir (repo + "/hyprland-patched")))));
    });
  };
  services.hypridle.enable = true;
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };
  security.polkit = {
    enable = true;
    enablePkexecWrapper = true;
  };
  services.gnome.gnome-keyring.enable = true;
  services.gvfs.enable = true;
  services.udisks2.enable = true;

  networking.networkmanager = {
    enable = true;
    wifi.powersave = true;
  };
  services.resolved.enable = true;
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    settings.publish = {
      disable-publishing = false;
      publish-addresses = true;
    };
  };
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };
  services.tailscale.enable = true;
  networking.firewall = {
    enable = true;
    trustedInterfaces = [ "tailscale0" ];
  };

  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    wireplumber.enable = true;
  };
  hardware.bluetooth.enable = true;
  services.power-profiles-daemon.enable = true;
  services.upower.enable = true;
  services.fwupd.enable = true;
  zramSwap = {
    enable = true;
    memoryPercent = 100;
    algorithm = "zstd";
    priority = 100;
  };
  systemd.oomd.enable = true;

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };
  programs.steam.enable = true;
  programs.steam.extraCompatPackages = [ pkgs.proton-ge-bin ];
  services.flatpak.enable = true;
  systemd.user.timers.flatpak-update = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "04:40";
      Persistent = true;
    };
  };
  programs.dconf.enable = true;
  programs.dconf.profiles.user.databases = [
    {
      settings."org/gnome/desktop/wm/preferences".button-layout = "appmenu:";
      settings."org/gnome/desktop/sound".event-sounds = false;
      settings."org/gnome/desktop/wm/preferences".audible-bell = false;
    }
  ];

  fonts.packages = with pkgs; [
    dejavu_fonts
    nerd-fonts.dejavu-sans-mono
    noto-fonts
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
    font-awesome
    terminus_font
  ];

  environment.systemPackages = with pkgs; [
    ours.deep-wallpaper
    xrandr
    quickshell
    (ghostty.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ (map (f: repo + "/ghostty-patched/${f}")
        (lib.filter (lib.hasSuffix ".patch") (lib.attrNames (builtins.readDir (repo + "/ghostty-patched")))));
      doCheck = false;
    }))
    (chromium.override {
      commandLineArgs = [
        "--ozone-platform=wayland"
        "--password-store=gnome-libsecret"
        "--enable-features=TouchpadOverscrollHistoryNavigation,OverlayScrollbar"
        "--no-default-browser-check"
      ];
    })
    mpv
    imv
    nautilus
    sushi
    ffmpegthumbnailer
    ours.shot
    ours.claude-desktop
    wl-clipboard
    brightnessctl
    pulseaudio
    alsa-utils
    socat
    jq
    gh
    vim
    btop
    fd
    ripgrep
    rsync
    unzip
    zip
    _7zz
    imagemagick
    inxi
    iw
    libinput
    android-tools
    bluez-tools
    efibootmgr
    exfatprogs
    dosfstools
    btrfs-progs
    mangohud
    udiskie
    xdg-terminal-exec
    whois
    usbutils
    pciutils
    (python3.withPackages (p: with p; [ numpy scipy pillow pygobject3 ]))
    gnupg
    adwaita-icon-theme
  ];
  environment.sessionVariables.XCURSOR_THEME = "Adwaita";
}

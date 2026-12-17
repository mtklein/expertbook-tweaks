{ config, lib, pkgs, repo, host, ours, ... }:

let
  skipEtc = [
    "systemd/system/"
    "systemd/user/"
    "udev/"
  ];
  executable = [ "NetworkManager/dispatcher.d/" ];
  filesUnder = dir:
    lib.flatten (lib.mapAttrsToList
      (name: type:
        if type == "directory" then map (f: "${name}/${f}") (filesUnder (dir + "/${name}"))
        else [ name ])
      (builtins.readDir dir));
  etcFrom = root:
    let
      dir = root + "/etc";
      wanted = f: !(lib.any (s: lib.hasPrefix s f) skipEtc);
    in
    lib.optionalAttrs (builtins.pathExists dir) (lib.listToAttrs (map
      (f: lib.nameValuePair f ({ source = dir + "/${f}"; }
        // lib.optionalAttrs (lib.any (s: lib.hasPrefix s f) executable) { mode = "0755"; }))
      (lib.filter wanted (filesUnder dir))));
  localFrom = root:
    let
      dir = root + "/usr/local";
    in
    lib.optionals (builtins.pathExists dir)
      (map (f: "L+ /usr/local/${f} - - - - ${dir + "/${f}"}") (filesUnder dir));
  startedBy = target: names: lib.genAttrs names (_: {
    overrideStrategy = "asDropin";
    wantedBy = [ target ];
    environment.PATH = lib.mkForce null;
  });
in
{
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
  system.autoUpgrade = {
    enable = true;
    flake = "'git+file:///home/mtklein/expertbook-tweaks?ref=master&dir=nixos#${config.networking.hostName}'";
    upgrade = false;
    flags = [ "--override-input" "nixpkgs" "github:NixOS/nixpkgs/nixos-26.11" "--no-write-lock-file" ];
  };
  systemd.services.nixos-upgrade = {
    preStart = ''
      until ${pkgs.getent}/bin/getent hosts api.github.com >/dev/null; do ${pkgs.coreutils}/bin/sleep 5; done
    '';
    startLimitBurst = 3;
    startLimitIntervalSec = 6 * 60 * 60;
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "10min";
    };
  };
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
  boot.plymouth = {
    enable = true;
    theme = "expertbook";
    themePackages = [ ours.system-files ];
  };
  boot.consoleLogLevel = 0;
  boot.kernelParams = [ "quiet" "splash" "loglevel=0" "rd.udev.log_level=0" "systemd.show_status=false" "vt.global_cursor_default=0" "zswap.enabled=0" ];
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

  environment.etc = etcFrom (repo + "/common/system") // etcFrom (repo + "/hosts/${host}/system") // {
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
    "expertbook/listen-models/silero_vad.onnx".source = ours.silero-vad;
    "expertbook/listen-models/smart-turn-v3.2-cpu.onnx".source = ours.smart-turn;
    "expertbook/listen-models/speaker.onnx".source = ours.speaker-model;
    "expertbook/listen-models/audio-tagging".source = ours.audio-tagging;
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
    "expertbook/bin".source = "${pkgs.symlinkJoin {
      name = "expertbook-bin";
      paths = [ ours.deep-wallpaper ];
    }}/bin";
  };
  systemd.user.settings.Manager.DefaultTimeoutStopSec = "15s";
  systemd.packages = [ ours.system-files ours.user-units ];
  services.udev.packages = [ ours.system-files ];
  systemd.user.services = startedBy "graphical-session.target" [ "shell" "deep-wallpaper" "listen" "speak-replies" "screen-audio" ]
    // startedBy "default.target" [ "charge-limit" ]
    // {
    bt-agent = {
      overrideStrategy = "asDropin";
      wantedBy = [ "default.target" ];
    };
    hypridle.environment.PATH = lib.mkForce null;
    flatpak-update = {
      description = "Update Flatpak apps";
      startLimitBurst = 3;
      startLimitIntervalSec = 6 * 60 * 60;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.flatpak}/bin/flatpak update --user --noninteractive --assumeyes";
        Restart = "on-failure";
        RestartSec = "10min";
      };
    };
  };
  systemd.user.timers.sun-times = {
    overrideStrategy = "asDropin";
    wantedBy = [ "timers.target" ];
  };
  systemd.user.paths.steam-busy = {
    overrideStrategy = "asDropin";
    wantedBy = [ "default.target" ];
  };
  systemd.tmpfiles.rules = [
    "d /usr/local 0755 root root -"
    "d /usr/local/bin 0755 root root -"
    "d /usr/local/share 0755 root root -"
    "d /usr/local/share/expertbook-tweaks 0755 root root -"
  ] ++ localFrom (repo + "/common/system") ++ localFrom (repo + "/hosts/${host}/system");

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
  services.getty.extraArgs = [ "--noclear" "--noissue" ];
  programs.hyprland = {
    enable = true;
    withUWSM = true;
    package = pkgs.hyprland.overrideAttrs (old: {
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
    allowedTCPPorts = [ 22 ];
    allowedUDPPorts = [ 5353 ];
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
  services.flatpak.enable = true;
  systemd.user.timers.flatpak-update = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "05:10";
      Persistent = true;
    };
  };
  programs.dconf.enable = true;
  programs.dconf.profiles.user.databases = [
    { settings."org/gnome/desktop/wm/preferences".button-layout = "appmenu:"; }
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
    ours.system-files
    (quickshell.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ (map (f: repo + "/quickshell-patched/${f}")
        (lib.filter (lib.hasSuffix ".patch") (lib.attrNames (builtins.readDir (repo + "/quickshell-patched")))));
    }))
    hypridle
    hyprsunset
    (ghostty.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ (map (f: repo + "/ghostty-patched/${f}")
        (lib.filter (lib.hasSuffix ".patch") (lib.attrNames (builtins.readDir (repo + "/ghostty-patched")))));
    }))
    (chromium.override {
      commandLineArgs = lib.filter (l: l != "" && !(lib.hasPrefix "#" l))
        (lib.splitString "\n" (builtins.readFile (repo + "/common/home/.config/chromium-flags.conf")));
    })
    mpv
    imv
    nautilus
    sushi
    ffmpegthumbnailer
    ours.shot
    wl-clipboard
    wtype
    brightnessctl
    pamixer
    pulseaudio
    alsa-utils
    socat
    jq
    git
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
    inotify-tools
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
    tzupdate
    whois
    usbutils
    pciutils
    (python3.withPackages (p: with p; [ numpy scipy pillow pygobject3 ]))
    gnupg
    adwaita-icon-theme
  ];
  environment.sessionVariables.XCURSOR_THEME = "Adwaita";
}

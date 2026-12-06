{ config, lib, pkgs, repo, ours, asus, ... }:

let
  disk = "/dev/disk/by-uuid/14be9e81-122a-4481-90a8-67f3cfd56b10";
  subvol = name: {
    device = disk;
    fsType = "btrfs";
    options = [ "subvol=${name}" "compress=zstd:3" "ssd" "space_cache=v2" ];
  };
  kernelExtras = config.boot.kernelPackages.callPackage ./expertbook-kernel.nix { inherit repo asus; };
  run = script: [ "" "${pkgs.bash}/bin/bash ${script}" ];
  python = pkgs.python3;
  sleepHook = script: pkgs.writeShellScript (baseNameOf script) ''
    export PATH=/run/wrappers/bin:/run/current-system/sw/bin
    exec ${pkgs.bash}/bin/bash ${script} "$@"
  '';
in
{
  networking.hostName = "ultra";

  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "thunderbolt" "usbhid" "usb_storage" "sd_mod" ];
  boot.initrd.kernelModules = [ "xe" ];
  boot.kernelModules = [ "kvm-intel" "b9406_mute_led" ];
  boot.extraModulePackages = [ kernelExtras.xe-patched kernelExtras.asus-wmi kernelExtras.mute-led ];
  boot.kernelParams = [
    "fred=on"
    "rtc_cmos.use_acpi_alarm=1"
    "video=DP-2:d"
    "xe.enable_dpcd_backlight=2"
    "xe.enable_panel_replay=0"
    "xe.enable_psr=1"
    "resume_offset=102009626"
  ];
  boot.extraModprobeConfig = ''
    options iwlwifi disable_11be=Y
    options hid_apple fnmode=2
  '';
  hardware.cpu.intel.updateMicrocode = true;
  nixpkgs.overlays = [
    (final: prev: {
      sof-firmware = if lib.versionAtLeast prev.sof-firmware.version "2026.09.2" then prev.sof-firmware else prev.sof-firmware.overrideAttrs {
        version = "2026.09.2";
        src = final.fetchurl {
          url = "https://github.com/thesofproject/sof-bin/releases/download/v2026.09.2/sof-bin-2026.09.2.tar.gz";
          hash = "sha256-X3vDCytcHmsNpVoz/ETit/Vq6bBpUu3N5hT1Hva5Q+E=";
        };
      };
    })
  ];
  hardware.firmware = [ ours.ish-firmware ];
  hardware.graphics.extraPackages = with pkgs; [ intel-media-driver vpl-gpu-rt ];

  boot.initrd.luks.devices.root = {
    device = "/dev/disk/by-partuuid/f6a358a7-b8a7-409a-b92a-8fa1377ab9db";
    allowDiscards = true;
  };
  boot.resumeDevice = "/dev/mapper/root";
  fileSystems."/" = subvol "@nixos";
  fileSystems."/nix" = subvol "@nix" // { neededForBoot = true; };
  fileSystems."/home" = subvol "@home";
  fileSystems."/swap" = subvol "@swap";
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/873B-0559";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };
  swapDevices = [ { device = "/swap/swapfile"; priority = 0; } ];

  environment.systemPackages = with pkgs; [
    ddcutil
    ours.udev-hid-bpf
    gcc
    gnumake
    clang
    cmake
    meson
    ninja
    pkg-config
    patch
    binutils
    perf
    ruby
    file
    lsof
    bc
    glib
    ffmpeg
    ripgrep-all
    inetutils
    wayland-utils
    xinput
    xrdb
    transmission_4-gtk
    gnome-disk-utility
    protontricks
  ];
  environment.etc = {
    "wireplumber/wireplumber.conf.d/52-disable-bt-sco-offload.conf".source = asus + "/audio-fix/52-disable-bt-sco-offload.conf";
    "expertbook/bin".source = lib.mkForce "${pkgs.symlinkJoin {
      name = "expertbook-bin";
      paths = [ ours.deep-wallpaper ours.clock-bridge ours.white-point-ctm ];
    }}/bin";
    "expertbook/spa-0.2".source = pkgs.symlinkJoin {
      name = "expertbook-spa";
      paths = [ "${pkgs.pipewire}/lib/spa-0.2" "${ours.aec-longtail}/lib/spa-0.2" ];
    };
    "libinput/local-overrides.quirks".source = repo + "/hosts/expertbook/system/usr/local/share/expertbook-tweaks/touchpad-pressure.quirks";
    "systemd/system-sleep/firmware-state".source = sleepHook (repo + "/hosts/expertbook/system/usr/lib/systemd/system-sleep/firmware-state");
    "systemd/system-sleep/keyboard-wake".source = sleepHook (repo + "/hosts/expertbook/system/usr/lib/systemd/system-sleep/keyboard-wake");
    "systemd/system-sleep/unmount-fuse".source = sleepHook (repo + "/common/system/usr/lib/systemd/system-sleep/unmount-fuse");
    "systemd/system-sleep/fprintd-resume".source = pkgs.writeShellScript "fprintd-resume" ''
      [ "$1" = post ] || exit 0
      ${pkgs.systemd}/bin/systemctl --no-block try-restart fprintd.service
    '';
    "systemd/system-sleep/keyboard-backlight".source = pkgs.writeShellScript "keyboard-backlight" ''
      [ "$1" = pre ] && [ "''${SYSTEMD_SLEEP_ACTION:-$2}" = hibernate ] || exit 0
      echo 0 >/sys/class/leds/asus::kbd_backlight/brightness
    '';
  };
  services.pipewire.extraLadspaPackages = [ pkgs.deepfilternet ];

  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="sound", KERNEL=="controlC*", KERNELS!="card*", RUN+="${pkgs.alsa-utils}/bin/alsactl restore $attr{device/number}"
    ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x8086", ATTR{device}=="0xe445", ATTR{power/control}="on"
    ACTION=="add|bind", SUBSYSTEM=="hid", ENV{MODALIAS}=="hid:b0018g0004v0000093Ap00004F05", RUN+="${ours.udev-hid-bpf}/bin/udev-hid-bpf add $sys$devpath ${ours.touchpad-bpf}/lib/firmware/hid/bpf/0010-expertbook__touchpad-stray-taps.bpf.o"
  '';

  hardware.i2c.enable = true;
  users.users.mtklein.extraGroups = [ "i2c" ];
  services.udev.extraHwdb = builtins.readFile (asus + "/touchpad-fix/61-pixart-4f05-pressure-fix.hwdb");
  services.hardware.bolt.enable = true;
  services.openssh.openFirewall = false;
  networking.firewall.allowedTCPPorts = lib.mkForce [ ];
  services.thermald.enable = true;
  systemd.services.fprintd.serviceConfig.TimeoutStopSec = 3;
  systemd.services.power-profiles-daemon.serviceConfig.ExecStart = [ "" "${config.services.power-profiles-daemon.package}/libexec/power-profiles-daemon --block-driver=platform_profile" ];
  services.fprintd.enable = true;
  security.pam.services = lib.genAttrs [ "sudo" "polkit-1" "login" ] (name: {
    rules.auth.lid-closed = {
      order = config.security.pam.services.${name}.rules.auth.fprintd.order - 1;
      control = "[success=1 default=ignore]";
      modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
      args = [ "quiet" "${pkgs.bash}/bin/sh" "/usr/local/share/expertbook-tweaks/lid-closed" ];
    };
  });
  environment.sessionVariables.TEXTDOMAINDIR = "${ours.fprintd-prompts}/share/locale";

  systemd.services.alsa-state = {
    description = "Save and restore the sound card's settings and mute light links";
    wantedBy = [ "multi-user.target" ];
    restartIfChanged = false;
    unitConfig.ConditionPathExistsGlob = "/dev/snd/control*";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "alsa";
      ExecStart = "-${pkgs.alsa-utils}/bin/alsactl restore";
      ExecStop = "-${pkgs.alsa-utils}/bin/alsactl store";
    };
  };
  systemd.services.rapl-sync = {
    overrideStrategy = "asDropin";
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ coreutils gnugrep gawk ];
    serviceConfig.ExecStart = run "/usr/local/bin/rapl-sync";
  };
  systemd.services.fn-keys-on = {
    overrideStrategy = "asDropin";
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ coreutils util-linux kmod ];
    serviceConfig.ExecStart = run "/usr/local/share/expertbook-tweaks/fn-keys-on";
  };
  systemd.services.lightbar-off = {
    overrideStrategy = "asDropin";
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ coreutils util-linux kmod ];
    serviceConfig.ExecStart = run "/usr/local/share/expertbook-tweaks/lightbar-off";
  };
  systemd.services.power-profile-bridge = {
    description = "Apply the power profile to every platform-profile handler";
    after = [ "power-profiles-daemon.service" ];
    partOf = [ "power-profiles-daemon.service" ];
    wantedBy = [ "power-profiles-daemon.service" ];
    path = with pkgs; [ coreutils gnugrep gawk glib power-profiles-daemon ];
    unitConfig.ConditionPathExistsGlob = "/sys/class/platform-profile/platform-profile-*";
    serviceConfig = {
      ExecStart = "${pkgs.bash}/bin/bash ${asus + "/power-profile-bridge/power-profile-bridge"}";
      Restart = "on-failure";
      RestartSec = 5;
    };
  };
  systemd.user.services.expertbook-mute-leds = {
    description = "Synchronize ASUS ExpertBook mute indicator LEDs";
    after = [ "pipewire.service" "pipewire-pulse.service" ];
    partOf = [ "graphical-session.target" ];
    wantedBy = [ "graphical-session.target" ];
    path = with pkgs; [ pulseaudio pipewire ];
    environment = {
      MUTE_LED_SPEAKER = "auto";
      MUTE_LED_MIC = "auto";
    };
    serviceConfig = {
      ExecStart = "${python}/bin/python3 ${asus + "/mute-led-fix/sync.py"}";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };

  system.stateVersion = "26.11";
}

{ config, lib, pkgs, repo, ours, asus, ... }:

let
  disk = "/dev/disk/by-uuid/14be9e81-122a-4481-90a8-67f3cfd56b10";
  subvol = name: {
    device = disk;
    fsType = "btrfs";
    options = [ "subvol=${name}" "compress=zstd:3" "ssd" "space_cache=v2" ];
  };
  kernelExtras = config.boot.kernelPackages.callPackage ./expertbook-kernel.nix { };
in
{
  networking.hostName = "ultra";

  systemd.services.nixos-upgrade.script =
    let
      asMe = "${pkgs.util-linux}/bin/runuser -u mtklein -- ${pkgs.coreutils}/bin/env HOME=/home/mtklein PATH=${lib.makeBinPath (with pkgs; [ bash coreutils diffutils gh git jq config.nix.package ])}:/run/current-system/sw/bin";
      lock = "${asMe} ${ours.libexec}/system-lock";
    in
    lib.mkForce ''
      rev=$(${lock} next)
      status=0
      ${config.system.build.nixos-rebuild}/bin/nixos-rebuild switch --refresh --no-write-lock-file \
        --override-input nixpkgs "github:NixOS/nixpkgs/$rev" --flake ${config.system.autoUpgrade.flake} || status=$?
      ${lock} keep || true
      exit $status
    '';

  systemd.services.nixos-upgrade.serviceConfig = {
    StateDirectory = "update-wake";
    ExecStartPost = "${pkgs.coreutils}/bin/touch /var/lib/update-wake/nixos-upgrade";
  };
  systemd.user.services.flatpak-update.serviceConfig.ExecStartPost = "${pkgs.coreutils}/bin/touch %S/flatpak-updated";
  systemd.services.update-retry = {
    description = "Run today's updates again if they have not succeeded";
    serviceConfig = {
      Type = "oneshot";
      Environment = "PATH=/run/current-system/sw/bin";
      ExecStart = "/etc/expertbook/libexec/update-wake retry";
    };
  };
  systemd.timers.update-retry = {
    wantedBy = [ "timers.target" ];
    timerConfig.OnCalendar = "*-*-* 10,16,22:40";
  };

  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "thunderbolt" "usbhid" "usb_storage" "sd_mod" ];
  boot.initrd.kernelModules = [ "xe" ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.extraModulePackages = [ kernelExtras.xe-patched kernelExtras.soundwire-patched kernelExtras.asus-wmi ];
  boot.kernelParams = [
    "fred=on"
    "rtc_cmos.use_acpi_alarm=1"
    "video=DP-2:d"
    "xe.enable_dpcd_backlight=2"
    "xe.enable_panel_replay=0"
    "xe.enable_psr=1"
    "resume_offset=102009626"
  ];
  boot.extraModprobeConfig = "options iwlwifi enable_ini=0";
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
  hardware.graphics.extraPackages = with pkgs; [ intel-media-driver vpl-gpu-rt intel-npu-driver ];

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
    ours.udev-hid-bpf
    ours.clock-bridge
    ours.fingerprint-storage
    ours.white-point-ctm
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
    transmission_4-gtk
    gnome-disk-utility
    protontricks
  ];
  environment.etc = {
    "wireplumber/wireplumber.conf.d/52-disable-bt-sco-offload.conf".source = asus + "/audio-fix/52-disable-bt-sco-offload.conf";
    "expertbook/spa-0.2".source = pkgs.symlinkJoin {
      name = "expertbook-spa";
      paths = [ "${pkgs.pipewire}/lib/spa-0.2" "${ours.aec-longtail}/lib/spa-0.2" ];
    };
  };

  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="sound", KERNEL=="controlC*", KERNELS!="card*", RUN+="${pkgs.alsa-utils}/bin/alsactl restore $attr{device/number}"
    ACTION=="add|bind", SUBSYSTEM=="hid", ENV{MODALIAS}=="hid:b0018g0004v0000093Ap00004F05", RUN+="${ours.udev-hid-bpf}/bin/udev-hid-bpf add $sys$devpath ${ours.touchpad-bpf}/lib/firmware/hid/bpf/0010-expertbook__touchpad-stray-taps.bpf.o"
  '';

  services.udev.extraHwdb = builtins.readFile (asus + "/touchpad-fix/61-pixart-4f05-pressure-fix.hwdb");
  services.hardware.bolt.enable = true;
  services.openssh.openFirewall = false;
  services.thermald.enable = true;
  systemd.services.fprintd.serviceConfig.TimeoutStopSec = 3;
  systemd.services.power-profiles-daemon.serviceConfig.ExecStart = [ "" "${config.services.power-profiles-daemon.package}/libexec/power-profiles-daemon --block-driver=platform_profile" ];
  services.fprintd = {
    enable = true;
    package = pkgs.fprintd.overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        install -Dm644 ${ours.fprintd-prompts}/share/locale/en/LC_MESSAGES/fprintd.mo $out/share/locale/en/LC_MESSAGES/fprintd.mo
      '';
    });
  };
  security.pam.services = lib.genAttrs [ "sudo" "polkit-1" "login" ] (name: {
    rules.auth.lid-closed = {
      order = config.security.pam.services.${name}.rules.auth.fprintd.order - 1;
      control = "[success=1 default=ignore]";
      modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
      args = [ "quiet" "${ours.libexec}/lid-closed" ];
    };
  });

  systemd.services.alsa-state = {
    description = "Save and restore the sound card's settings and mute light links";
    wantedBy = [ "sound.target" ];
    after = [ "sound.target" ];
    restartIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      StateDirectory = "alsa";
      ExecStart = "-${pkgs.alsa-utils}/bin/alsactl restore";
      ExecStop = "-${pkgs.alsa-utils}/bin/alsactl store";
    };
  };
  systemd.services.rapl-sync.path = with pkgs; [ coreutils gnugrep gawk ];
  systemd.services.fn-keys-on.path = with pkgs; [ coreutils util-linux kmod ];
  systemd.services.lightbar-off.path = with pkgs; [ coreutils util-linux kmod ];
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

  system.stateVersion = "26.11";
}

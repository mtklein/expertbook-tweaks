{ lib, pkgs, repo, ours, newer, ... }:

let
  disk = "/dev/disk/by-uuid/99b5adf1-1f85-4030-9473-31d0be8f840a";
  subvol = name: {
    device = disk;
    fsType = "btrfs";
    options = [ "subvol=${name}" "compress=zstd:3" "ssd" "discard=async" "space_cache=v2" ];
  };
in
{
  networking.hostName = "mini";

  boot.loader.systemd-boot.enable = lib.mkForce false;
  boot.loader.limine = {
    enable = true;
    maxGenerations = 10;
    style.wallpapers = [ ];
  };

  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "thunderbolt" "usbhid" "usb_storage" "sd_mod" "sdhci_pci" ];
  boot.kernelModules = [ "kvm-amd" ];
  boot.initrd.kernelModules = [ "amdgpu" ];
  hardware.cpu.amd.updateMicrocode = true;

  boot.initrd.luks.devices.root = {
    device = "/dev/disk/by-partuuid/57a15c14-d5b0-4a8c-b692-16d94b5e5c05";
    allowDiscards = true;
  };
  fileSystems."/" = subvol "@nixos";
  fileSystems."/nix" = subvol "@nix" // { neededForBoot = true; };
  fileSystems."/home" = subvol "@home";
  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/34BA-C405";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  environment.systemPackages = [ pkgs.ryzenadj ];
  environment.etc."expertbook/listen-env".source = pkgs.python3.withPackages (p: [ p.sherpa-onnx p.numpy p.onnxruntime ]);
  environment.etc."expertbook/listen-models/sherpa-onnx-nemo-parakeet-tdt-0.6b-v2-int8".source = ours.parakeet;
  environment.etc."expertbook/llama".source = newer.legacyPackages.${pkgs.stdenv.hostPlatform.system}.llama-cpp-vulkan;
  systemd.services.fan-curve = {
    overrideStrategy = "asDropin";
    wantedBy = [ "multi-user.target" ];
    restartTriggers = [ (repo + "/hosts/winmini/system/usr/local/bin/fan-curve") ];
    serviceConfig.ExecStart = [ "" "${pkgs.python3}/bin/python3 /usr/local/bin/fan-curve" ];
  };
  systemd.services.power-cap = {
    overrideStrategy = "asDropin";
    wantedBy = [ "graphical.target" ];
    restartTriggers = [ (repo + "/hosts/winmini/system/usr/local/bin/power-cap") ];
    path = [ pkgs.ryzenadj pkgs.power-profiles-daemon pkgs.coreutils ];
  };

  systemd.packages = [
    (pkgs.runCommand "mic-wake-unit" { } ''
      install -Dm644 ${repo + "/hosts/winmini/home/.config/systemd/user/mic-wake.service"} $out/lib/systemd/user/mic-wake.service
    '')
  ];
  systemd.user.services.mic-wake = {
    overrideStrategy = "asDropin";
    wantedBy = [ "wireplumber.service" ];
    environment.PATH = lib.mkForce null;
  };

  system.stateVersion = "26.11";
}

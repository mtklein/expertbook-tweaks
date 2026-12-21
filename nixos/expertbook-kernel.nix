{ lib, kernel, kernelModuleMakeFlags, stdenv, flex, bison, bc, python3, elfutils, zlib, openssl, pahole, repo, asus }:

let
  install = "INSTALL_MOD_PATH=$out INSTALL_MOD_DIR=updates DEPMOD=true";
in
{
  xe-patched = stdenv.mkDerivation {
    pname = "xe-patched";
    version = kernel.version;
    src = kernel.src;
    patches = [ ./01-sdp-header-word-last.patch ];
    nativeBuildInputs = kernel.nativeBuildInputs ++ kernel.moduleBuildDependencies ++ [ flex bison bc python3 elfutils zlib openssl pahole ];
    postPatch = "patchShebangs scripts tools";
    makeFlags = lib.filter (f: !(lib.hasPrefix "KBUILD_OUTPUT=" f || lib.hasPrefix "KRUSTFLAGS=" f)) kernelModuleMakeFlags;
    buildPhase = ''
      cp ${kernel.configfile} .config
      make $makeFlags olddefconfig
      make $makeFlags -j$NIX_BUILD_CORES modules_prepare
      cp ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build/Module.symvers .
      make $makeFlags -j$NIX_BUILD_CORES M=drivers/gpu/drm/xe modules
    '';
    installPhase = "make $makeFlags M=drivers/gpu/drm/xe modules_install ${install}";
  };

  soundwire-patched = stdenv.mkDerivation {
    pname = "soundwire-patched";
    version = kernel.version;
    src = kernel.src;
    patches = [ ./soundwire-alert-recheck.patch ];
    nativeBuildInputs = kernel.nativeBuildInputs ++ kernel.moduleBuildDependencies ++ [ flex bison bc python3 elfutils zlib openssl pahole ];
    postPatch = "patchShebangs scripts tools";
    makeFlags = lib.filter (f: !(lib.hasPrefix "KBUILD_OUTPUT=" f || lib.hasPrefix "KRUSTFLAGS=" f)) kernelModuleMakeFlags;
    buildPhase = ''
      cp ${kernel.configfile} .config
      make $makeFlags olddefconfig
      make $makeFlags -j$NIX_BUILD_CORES modules_prepare
      cp ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build/Module.symvers .
      make $makeFlags -j$NIX_BUILD_CORES M=drivers/soundwire modules
    '';
    installPhase = "make $makeFlags M=drivers/soundwire modules_install ${install}";
  };

  asus-wmi = stdenv.mkDerivation {
    pname = "asus-wmi-patched";
    version = kernel.version;
    src = kernel.src;
    patches = [ ./asus-wmi-keyboard-light.patch ];
    nativeBuildInputs = kernel.moduleBuildDependencies;
    makeFlags = kernelModuleMakeFlags;
    buildPhase = ''
      mkdir module
      cp drivers/platform/x86/asus-wmi.[ch] module/
      echo "obj-m := asus-wmi.o" > module/Makefile
      make $makeFlags -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build M=$PWD/module modules
    '';
    installPhase = "make $makeFlags -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build M=$PWD/module modules_install ${install}";
  };

  mute-led = stdenv.mkDerivation {
    pname = "b9406-mute-led";
    version = "0.3";
    src = asus + "/mute-led-fix/dkms/b9406-mute-led-0.3";
    nativeBuildInputs = kernel.moduleBuildDependencies;
    makeFlags = kernelModuleMakeFlags;
    buildPhase = "make $makeFlags -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build M=$PWD modules";
    installPhase = "make $makeFlags -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build M=$PWD modules_install ${install}";
  };
}

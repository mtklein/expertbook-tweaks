{ lib, pkgs, repo, host, ours, ... }:

let
  roots = [ (repo + "/common") (repo + "/hosts/${host}") ];
  filesUnder = dir:
    lib.flatten (lib.mapAttrsToList
      (name: type:
        if type == "directory" then map (f: "${name}/${f}") (filesUnder (dir + "/${name}"))
        else [ name ])
      (builtins.readDir dir));
  under = sub: lib.concatMap
    (root:
      let dir = root + "/${sub}"; in
      lib.optionals (builtins.pathExists dir) (map (f: { name = f; path = dir + "/${f}"; }) (filesUnder dir)))
    roots;
  wantedBy = path: lib.concatMap (line: lib.splitString " " (lib.removePrefix "WantedBy=" line))
    (lib.filter (lib.hasPrefix "WantedBy=") (lib.splitString "\n" (builtins.readFile path)));
  enabled = kind: suffix: extra: lib.listToAttrs (lib.concatMap
    (unit: lib.optional (lib.hasSuffix suffix unit.name && !(lib.hasInfix "/" unit.name) && wantedBy unit.path != [ ])
      (lib.nameValuePair (lib.removeSuffix suffix unit.name) ({
        overrideStrategy = "asDropin";
        wantedBy = wantedBy unit.path;
      } // extra)))
    (under "units/${kind}"));
  sleepHook = script: pkgs.writeShellScript (baseNameOf script) ''
    export PATH=/run/wrappers/bin:/run/current-system/sw/bin
    exec ${pkgs.bash}/bin/bash ${script} "$@"
  '';
in
{
  environment.etc =
    lib.listToAttrs (map (f: lib.nameValuePair f.name { source = f.path; }) (under "etc"))
    // lib.listToAttrs (map (f: lib.nameValuePair "systemd/system-sleep/${f.name}" { source = sleepHook f.path; }) (under "sleep"))
    // { "expertbook/libexec".source = ours.libexec; };
  environment.systemPackages = [ ours.system-files ];
  systemd.packages = [ ours.system-files ];
  services.udev.packages = [ ours.system-files ];
  systemd.services = enabled "system" ".service" { };
  systemd.user.services = enabled "user" ".service" { environment.PATH = lib.mkForce null; };
  systemd.user.timers = enabled "user" ".timer" { };
  systemd.user.paths = enabled "user" ".path" { };
  boot.plymouth = {
    enable = true;
    theme = "expertbook";
    themePackages = [ ours.system-files ];
  };
}

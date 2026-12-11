{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  inputs.newer.url = "github:NixOS/nixpkgs/nixos-unstable";
  inputs.asus = {
    url = "github:burakgon/asus-expertbook-linux";
    flake = false;
  };

  outputs = { nixpkgs, newer, asus, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      repo = ./..;
      ours = host: import ./packages.nix { inherit pkgs repo host; };
      machine = host: modules: nixpkgs.lib.nixosSystem {
        inherit system;
        specialArgs = { inherit repo host asus newer; ours = ours host; };
        modules = [ ./desktop.nix ] ++ modules;
      };
    in
    {
      packages.${system} = ours "winmini";
      nixosConfigurations.mini = machine "winmini" [ ./winmini.nix ];
      nixosConfigurations.ultra = machine "expertbook" [ ./expertbook.nix ];
    };
}

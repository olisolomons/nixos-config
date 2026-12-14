{
  description = "My Nix/NixOS configuration";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";
    nur = {
      url = "github:nix-community/NUR";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    xmonad-config = {
      url = "path:./modules/xmonad";
      inputs.nixpkgs.follows = "nixpkgs-unstable"; # matches ghc912 / modern xmonad & xmobar
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
      nixpkgs-unstable,
      nur,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      unstable = import nixpkgs-unstable {
        inherit system;
        config.allowUnfree = true;
      };
      overlays = [ nur.overlays.default ];
      hmModule = host: {
        home-manager.useGlobalPkgs = true;
        home-manager.useUserPackages = true;
        home-manager.extraSpecialArgs = { inherit inputs unstable; };
        home-manager.users.oli = import ./hosts/${host}/home.nix;
      };
    in
    {
      nixosConfigurations = {
        adele = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            { nixpkgs.overlays = overlays; }
            ./hosts/adele/configuration.nix
            home-manager.nixosModules.home-manager
            (hmModule "adele")
          ];
        };

        lenny = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs unstable; };
          modules = [
            { nixpkgs.overlays = overlays; }
            ./hosts/lenny/configuration.nix
            home-manager.nixosModules.home-manager
            (hmModule "lenny")
          ];
        };

        dell-xps = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            { nixpkgs.overlays = overlays; }
            ./hosts/dell-xps/configuration.nix
            home-manager.nixosModules.home-manager
            (hmModule "dell-xps")
          ];
        };
      };
    };
}

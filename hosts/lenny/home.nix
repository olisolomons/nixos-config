{ pkgs, unstable, ... }:

{
  imports = [
    ../../modules/home-manager/common.nix
    ../../home-manager/i3.nix
  ];

  home.stateVersion = "24.05";

  home.packages = with pkgs; [
    unzip
    zip
    claude-code
    unstable.proton-vpn
  ];

  services.udiskie = {
    enable = true;
    tray = "auto"; # Adds a tray icon in polybar/i3bar to unmount drives safely
  };
  systemd.user.services.protonvpn-app = {
    Unit = {
      Description = "Proton VPN GUI Application";
      # Wait until i3/X11 session and D-Bus/tray are up
      After = [
        "graphical-session.target"
        "tray.target"
      ];
      PartOf = [ "graphical-session.target" ];
    };

    Service = {
      Type = "simple";
      # Use the full Nix store path if protonvpn-app is in your pkgs;
      # otherwise keep "protonvpn-app" if installed system-wide in NixOS.
      ExecStart = "${unstable.proton-vpn}/bin/protonvpn-app";
      Restart = "on-failure";
      RestartSec = 5;
    };

    Install = {
      WantedBy = [ "graphical-session.target" ];
    };
  };
}

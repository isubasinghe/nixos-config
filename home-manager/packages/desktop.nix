# Desktop: GUI applications, media, office
{ config, lib, pkgs, ... }:

{
  # nixGL is a no-op on NixOS and supplies host graphics drivers on Pop!_OS.
  home.packages = map config.lib.nixGL.wrap (with pkgs; [
    slack
    whatsapp-electron
    kitty
    cheese
    spotify
    vlc
    obs-studio
    libreoffice-qt
    feh
    nautilus
    deluge
    arandr
    screenkey
    multilockscreen
    paprefs
    pavucontrol
    pasystray
    # Temporarily reuse the installed Firefox ESR runtime for Zotero. The
    # NSS 3.125 variant is missing from our binary caches and rebuilds Firefox.
    # Remove this override once that variant is available in a cache.
    (zotero.override {
      firefox-esr-140-unwrapped = firefox-esr-140-unwrapped.override {
        nss_esr_3_125 = nss_esr;
      };
    })
    insomnia
    godot_4
  ]) ++ (with pkgs; [
    asciinema
    libnotify
    playerctl
    pulsemixer
    distrobox
  ]) ++ lib.optionals (!config.targets.genericLinux.enable) [
    # VirtualBox must match the host kernel modules on non-NixOS machines.
    pkgs.virtualbox
  ];
}

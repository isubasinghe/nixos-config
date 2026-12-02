# Desktop: GUI applications, media, office
{ config, lib, pkgs, ... }:

{
  # nixGL is a no-op on NixOS and supplies host graphics drivers on Pop!_OS.
  home.packages = map config.lib.nixGL.wrap (with pkgs; [
    slack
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
    zotero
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

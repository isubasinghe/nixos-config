# Pop!_OS desktop; root-level integration lives in hosts/pop-os.
{ config, pkgs, inputs, lib, ... }:

let
  firefox = config.lib.nixGL.wrap pkgs.firefox;
in
{
  imports = [
    ./profiles/common.nix
    ./programs/zsh
    ./programs/starship
    ./programs/tmux
    ./programs/zoxide
    ./programs/neovim
    ./programs/remind
    ./programs/wezterm
    ./programs/ghostty
    ./programs/hyprland
    ./packages/cli-tools.nix
    ./packages/dev-tools.nix
    ./packages/k8s.nix
    ./packages/academic.nix
    ./packages/desktop.nix
  ];

  programs.waybar.settings.mainBar."hyprland/workspaces".persistent-workspaces = {
    "*" = [ 1 2 3 4 5 6 7 8 9 10 ];
  };

  fonts.fontconfig.enable = true;

  xdg.portal = {
    enable = true;
    # The Hyprland module supplies its matching portal package.
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    config.hyprland = {
      default = [ "hyprland" "gtk" ];
      "org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
    };
  };

  # Ensure D-Bus activation uses the Nix portal units on the host distro.
  systemd.user.packages = [ pkgs.xdg-desktop-portal ] ++ config.xdg.portal.extraPortals;

  targets.genericLinux.enable = true;
  targets.genericLinux.nixGL = {
    packages = inputs.nixgl.packages;
    defaultWrapper = "mesa";
    offloadWrapper = "nvidiaPrime";
    installScripts = [ "mesa" ];
    vulkan.enable = true;
  };

  home = {
    username = "isubasinghe";
    homeDirectory = "/home/isubasinghe";
    packages = [
      # Pin the latest upstream release independently of the Nixpkgs snapshot.
      # Checksum: https://downloads.claude.ai/claude-code-releases/2.1.335/manifest.json
      (pkgs.claude-code.override {
        manifest = {
          version = "2.1.335";
          platforms.linux-x64.checksum = "bddfd8542422b9ffa26d9d21e5cad439fa825a211ec471cbe36b79ba51fbd848";
        };
      })
      (config.lib.nixGL.wrap pkgs.gnome-disk-utility)
      firefox
      (config.lib.nixGL.wrap pkgs.discord)
      (config.lib.nixGL.wrap pkgs._1password-gui)
      pkgs.nerd-fonts.jetbrains-mono
      pkgs.nerd-fonts.fira-code
    ];
  };

  home.sessionPath = [ "/run/system-manager/sw/bin" ];

  xdg.desktopEntries.firefox-nix = {
    name = "Firefox (Nix)";
    # Keep the MIME handler without duplicating Firefox in application menus.
    noDisplay = true;
    genericName = "Web Browser";
    exec = "${firefox}/bin/firefox %U";
    icon = "firefox";
    terminal = false;
    categories = [ "Network" "WebBrowser" ];
    mimeType = [ "text/html" "application/xhtml+xml" "x-scheme-handler/http" "x-scheme-handler/https" ];
  };

  # Update only browser associations, preserving unrelated user MIME settings.
  # Native Firefox cannot use the Nix libraries inherited from nixGL terminals.
  home.activation.defaultWebBrowser = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    run ${pkgs.xdg-utils}/bin/xdg-mime default firefox-nix.desktop \
      x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml
  '';

  dconf.settings."org/gnome/desktop/default-applications/terminal" = {
    exec = "ghostty";
    exec-arg = "";
  };

  # Override the Flatpak launcher with the Home Manager build. Older Flatpak
  # releases have a scroll-margin bug and use a separate config directory.
  xdg.desktopEntries."org.wezfurlong.wezterm" = {
    name = "WezTerm";
    comment = "Wez's Terminal Emulator";
    exec = "${config.programs.wezterm.package}/bin/wezterm start --always-new-process --cwd .";
    icon = "org.wezfurlong.wezterm";
    terminal = false;
    categories = [ "System" "TerminalEmulator" "Utility" ];
    settings.StartupWMClass = "org.wezfurlong.wezterm";
  };

  programs.zsh.initContent = lib.mkAfter ''
    export GOPATH="/home/isubasinghe/go"
    export PATH="$GOPATH/bin:$PATH"
  '';

  home.stateVersion = "24.05";
}

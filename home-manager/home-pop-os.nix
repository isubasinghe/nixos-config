# Pop!_OS desktop; root-level integration lives in hosts/pop-os.
{ config, pkgs, inputs, lib, ... }:

let
  firefox = config.lib.nixGL.wrap pkgs.firefox;
  # Steam's FHS environment supplies its own glibc. Point graphics discovery
  # at Nix Mesa inside that environment; Pop!_OS has no /run/opengl-driver.
  mesaDrivers = [ pkgs.mesa pkgs.pkgsi686Linux.mesa ];
  mesaPath = suffix: lib.concatMapStringsSep ":" (p: "${p}/${suffix}") mesaDrivers;
  steam = pkgs.steam.override {
    extraEnv = {
      LIBGL_DRIVERS_PATH = mesaPath "lib/dri";
      LIBVA_DRIVERS_PATH = mesaPath "lib/dri";
      VDPAU_DRIVER_PATH = mesaPath "lib/vdpau";
      GBM_BACKENDS_PATH = mesaPath "lib/gbm";
      __EGL_VENDOR_LIBRARY_DIRS = mesaPath "share/glvnd/egl_vendor.d";
    };
    extraProfile = ''
      # Include both architectures and override paths inherited from nixGL.
      steam_icds=( ${pkgs.mesa}/share/vulkan/icd.d/*.json ${pkgs.pkgsi686Linux.mesa}/share/vulkan/icd.d/*.json )
      export VK_DRIVER_FILES="$(IFS=:; echo "''${steam_icds[*]}")"
      export VK_ICD_FILENAMES="$VK_DRIVER_FILES"
      unset VK_LAYER_PATH VK_ADD_DRIVER_FILES
    '';
  };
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
      # Follow upstream releases through the regularly updated agent packages.
      inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.claude-code
      (config.lib.nixGL.wrap pkgs.gnome-disk-utility)
      firefox
      steam
      (config.lib.nixGL.wrap pkgs.discord)
      (config.lib.nixGL.wrap pkgs._1password-gui)
      (config.lib.nixGL.wrap pkgs.mullvad-vpn)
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

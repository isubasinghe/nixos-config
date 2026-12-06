{ pkgs, lib, ... }:

let
  hyprlandLauncher = pkgs.writeShellScript "start-hyprland-nix" ''
    export XDG_STATE_HOME="''${XDG_STATE_HOME:-$HOME/.local/state}"
    mkdir -p "$XDG_STATE_HOME"
    if [ -f "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh" ]; then
      . "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh"
    fi
    export PATH="$HOME/.nix-profile/bin:/run/system-manager/sw/bin:$PATH"
    exec "$HOME/.nix-profile/bin/Hyprland" \
      >>"$XDG_STATE_HOME/hyprland-session.log" 2>&1
  '';

  hyprlandSession = pkgs.writeText "hyprland-nix.desktop" ''
    [Desktop Entry]
    Name=Hyprland (Nix)
    Comment=Hyprland managed by Home Manager
    Exec=${hyprlandLauncher}
    TryExec=${hyprlandLauncher}
    Type=Application
    DesktopNames=Hyprland
    X-GDM-SessionRegisters=true
  '';

  dockerConfig = pkgs.writeText "docker-daemon.json" (builtins.toJSON {
    hosts = [ "unix:///run/docker.sock" ];
    group = "docker";
    # Keep this separate from any previously installed distro Docker daemon.
    data-root = "/var/lib/docker-nix";
    exec-root = "/run/docker-nix";
  });
in
{
  nixpkgs.hostPlatform = "x86_64-linux";
  nixpkgs.config.allowUnfree = true;

  # Pop!_OS reports ID=pop rather than ubuntu. Boot, kernel drivers, the
  # display manager, NetworkManager and PipeWire remain owned by Pop!_OS.
  system-manager.allowAnyDistro = true;
  system-manager.preActivationAssertions.popOsHost = {
    enable = true;
    script = ''
      . /etc/os-release
      if [ "$ID" != pop ]; then
        echo "The pop-os target must be activated on Pop!_OS."
        exit 1
      fi
      if [ ! -x /usr/sbin/sshd ]; then
        echo "Install Pop!_OS's openssh-server package before activation."
        exit 1
      fi
      if ! getent passwd isubasinghe >/dev/null; then
        echo "The pop-os target expects the existing isubasinghe account."
        exit 1
      fi
    '';
  };

  systemd.tmpfiles.settings."10-hyprland-nix" = {
    "/usr/share/wayland-sessions/hyprland-nix.desktop"."L+".argument = "${hyprlandSession}";
  };

  security.wrappers = {
    unix_chkpwd = {
      source = "${pkgs.linux-pam}/bin/unix_chkpwd";
      owner = "root";
      group = "root";
      setuid = true;
      permissions = "u+rx,g+x,o+x";
    };
    slack-chrome-sandbox = {
      source = "${pkgs.slack}/lib/slack/chrome-sandbox";
      owner = "root";
      group = "root";
      setuid = true;
    };
  };

  environment.systemPackages = with pkgs; [
    vim
    wget
    git
    gcc
    cmake
    bash
    home-manager
    docker
    docker-compose
    gptfdisk
    parted
    gpart
    nerd-fonts.jetbrains-mono
    nerd-fonts.fira-code
  ];

  environment.etc = {
    "fonts/conf.d/99-system-manager.conf".text = ''
      <?xml version="1.0"?>
      <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
      <fontconfig>
        <dir>/run/system-manager/sw/share/fonts</dir>
      </fontconfig>
    '';
    "sudoers.d/90-system-manager-path" = {
      text = ''
        Defaults secure_path="/run/system-manager/sw/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin"
      '';
      mode = "0440";
    };
    "pam.d/hyprlock".text = ''
      #%PAM-1.0
      auth       required   pam_unix.so
      account    required   pam_unix.so
      password   required   pam_unix.so
      session    required   pam_unix.so
    '';
  };

  # The system-manager SSH module uses the distro's sshd and PAM stack.
  # Install openssh-server on Pop!_OS before the first activation.
  services.openssh = {
    enable = true;
    openFirewall = false;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      GatewayPorts = "yes";
    };
  };
  systemd.services.ssh-system-manager.aliases = lib.mkForce [ ];

  # Keep the daemon and Home Manager GUI on the same Mullvad package.
  # Pop!_OS supplies DNS integration through systemd-resolved.
  systemd.services.mullvad-daemon = {
    description = "Mullvad VPN daemon";
    wantedBy = [ "system-manager.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "NetworkManager.service" "systemd-resolved.service" ];
    startLimitBurst = 5;
    startLimitIntervalSec = 20;
    serviceConfig = {
      ExecStartPre = "${pkgs.kmod}/bin/modprobe tun";
      ExecStart = "${pkgs.mullvad-vpn}/bin/mullvad-daemon -v --disable-stdout-timestamps";
      Restart = "always";
      RestartSec = 1;
    };
  };

  # The SSH module already masks ssh.service and ssh.socket. Also cover the
  # sshd alias and prevent distro socket activation of the Docker daemon.
  systemd.maskedUnits = [ "sshd.service" "docker.socket" ];

  users.groups.docker.members = [ "isubasinghe" ];
  system.checks = [
    (pkgs.runCommand "check-docker-config" { } ''
      ${pkgs.docker}/bin/dockerd --validate --config-file=${dockerConfig}
      touch $out
    '')
  ];
  systemd.services.docker = {
    description = "Docker Application Container Engine (Nix)";
    wantedBy = [ "system-manager.target" ];
    wants = [ "network-online.target" ];
    requires = [ "userborn.service" ];
    after = [ "network-online.target" "userborn.service" ];
    path = with pkgs; [ docker iproute2 iptables kmod procps util-linux xz apparmor-parser ];
    serviceConfig = {
      Type = "notify";
      ExecStart = "${pkgs.docker}/bin/dockerd --config-file=${dockerConfig}";
      Restart = "on-failure";
      RestartSec = 2;
      Delegate = true;
      KillMode = "process";
      TasksMax = "infinity";
      LimitNOFILE = "infinity";
      LimitNPROC = "infinity";
      LimitCORE = "infinity";
      TimeoutStartSec = 0;
    };
  };
}

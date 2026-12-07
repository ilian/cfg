{ config, lib, ...} :

with lib;

{
  imports = [
    ../common
  ];

  users.users.ili = {
    createHome = true;
    isNormalUser = true;
    extraGroups = [
     "wheel"
     "audio"
     "dialout" # Full access to serial ports
    ] ++ optionals config.networking.networkmanager.enable [ "networkmanager" ]
      ++ optionals config.virtualisation.docker.enable [ "docker" ]
      ++ optionals config.virtualisation.podman.enable [ "podman" ]
      ++ optionals config.virtualisation.libvirtd.enable [ "libvirtd" ]
      ++ optionals config.services.jack.jackd.enable [ "jackaudio" ]
      ++ optionals config.hardware.i2c.enable [ "i2c" ]
      ++ optionals config.programs.wireshark.enable [ "wireshark" ];
    openssh.authorizedKeys.keyFiles =
      mapAttrsToList (name: _: ./ssh-keys + "/${name}")
                     (builtins.readDir ./ssh-keys);
    # Keeps the Rex server and its sessions running while logged out
    linger = true;
  };

  home-manager.users.ili = {
    imports = [
      ./base
    ] ++ optionals config.ili.dev.enable [ ./dev ]
      ++ optionals (
      config.services.xserver.enable ||
      config.services.displayManager.sddm.wayland.enable
    ) [ ../common/graphical ./graphical ];

    # Personal Rex server, which Rex clients reach over SSH
    services.rex.enable = true;
    # home-manager doesn't manage ~/.ssh/config, so the guard goes system-wide
    programs.rex.sshGuard = false;
  };

  # Rex for iOS needs hmac-sha2-256, which NixOS' MACs leave out. Added at the
  # default's priority, so it extends the default list instead of replacing it.
  services.openssh.settings.Macs = mkOptionDefault [ "hmac-sha2-256" ];

  # Keeps ssh from a Rex terminal sending TERM=xterm-rex to hosts without the
  # entry, as Rex's NixOS module does
  programs.ssh.extraConfig = mkAfter ''
    Include ${config.home-manager.users.ili.programs.rex.package}/share/rex/ssh_config.d/50-rex.conf
  '';

  # The setuid fusermount3 lets sshfs mount as the user
  programs.fuse.enable = true;

  # Don't require a password to login if disk encryption is enabled
  services.displayManager.autoLogin = mkIf (config.boot.initrd.luks.devices != {}) {
    enable = true;
    user = "ili";
  };
}

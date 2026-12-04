# soju IRC bouncer, reachable through Tailscale only. WireGuard already
# encrypts the connection, so soju listens without TLS.
#
# Create the user with:
#   sudo sojuctl user create -username ili -password <password> -admin
let
  port = 6667;
in
{
  services.soju = {
    enable = true;
    listen = [ "irc+insecure://:${toString port}" ];
    # The module defaults to ZNC-style log files, which drop message tags and
    # can't be searched.
    messageStoreDriver = "db";
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ port ];
}

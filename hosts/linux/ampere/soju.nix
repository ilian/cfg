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
    # The module's logging writes ZNC-style log files, which drop message tags
    # and can't be searched. soju's own default stores messages in its database.
    enableMessageLogging = false;
  };

  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ port ];
}

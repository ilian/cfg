# Pushover notifications when a drive starts failing: smartd sends what the
# drives report about their health, ZED the errors ZFS runs into on them.
#
# The credentials of the Pushover application are kept out of the repo in
# /etc/secrets/pushover, readable only by root:
#   PUSHOVER_TOKEN=<the application's API token>
#   PUSHOVER_USER=<your user key>
# `echo Hello | sudo pushover Test` sends a test notification.
{ config, lib, pkgs, ... }:

let
  pushover = pkgs.writeShellApplication {
    name = "pushover";
    runtimeInputs = [ pkgs.coreutils pkgs.curl ];
    text = ''
      # Usage: pushover TITLE < MESSAGE
      # Exits with 75 when the request may be repeated
      # shellcheck source=/dev/null
      . /etc/secrets/pushover
      # Pushover's limits
      title=''${1:0:250}
      message=$(cat)
      message=''${message:0:1024}

      # The credentials go through curl's config on stdin, as printf is a
      # builtin they don't show up in any process' arguments
      response=$(printf 'data-urlencode = "%s=%s"\n' token "$PUSHOVER_TOKEN" user "$PUSHOVER_USER" \
        | curl --silent --show-error --max-time 20 --write-out '\n%{http_code}' \
          --config - \
          --data-urlencode "title=$title" \
          --data-urlencode "message=''${message:-$title}" \
          https://api.pushover.net/1/messages.json) || exit 75
      case ''${response##*$'\n'} in
        200) ;;
        # Pushover asks not to repeat requests it rejected
        4??) echo "''${response%$'\n'*}" >&2; exit 1 ;;
        *) echo "''${response%$'\n'*}" >&2; exit 75 ;;
      esac
    '';
  };

  # smartd waits for its notification script to finish, so the daemons hand
  # their notifications to a transient unit, which sends them once the network
  # is up and retries while Pushover can't be reached
  queue = pkgs.writeShellApplication {
    name = "pushover-queue";
    runtimeInputs = [ pkgs.coreutils config.systemd.package ];
    text = ''
      # Usage: pushover-queue TITLE < MESSAGE
      exec systemd-run --no-block --quiet \
        --setenv=PUSHOVER_TITLE="$1" --setenv=PUSHOVER_MESSAGE="$(cat)" \
        --property=Wants=network-online.target --property=After=network-online.target \
        --property=RestartForceExitStatus=75 --property=RestartSec=30s \
        --property=RestartSteps=8 --property=RestartMaxDelaySec=1h \
        ${pkgs.writeShellScript "pushover-send" ''
          printf '%s' "$PUSHOVER_MESSAGE" | ${lib.getExe pushover} "$PUSHOVER_TITLE"
        ''}
    '';
  };

  smartdNotify = pkgs.writeShellScript "smartd-pushover" ''
    printf '%s\n\n%s\n' "$SMARTD_MESSAGE" "$SMARTD_DEVICEINFO" | ${lib.getExe queue} "$SMARTD_SUBJECT"
  '';

  # ZED has no zedlet for the I/O and checksum errors of a device, which ZFS
  # repairs as long as another copy of the block is intact
  zedDeviceErrorNotify = pkgs.writeShellScript "device-error-notify" ''
    . "$ZED_ZEDLET_DIR/zed.rc"
    . "$ZED_ZEDLET_DIR/zed-functions.sh"
    zed_rate_limit "$ZEVENT_POOL;$ZEVENT_VDEV_GUID;$ZEVENT_SUBCLASS;notify" || exit 3

    umask 077
    note=$(mktemp)
    cat > "$note" <<EOF
    ZFS has detected a device error:

       eid: $ZEVENT_EID
     class: $ZEVENT_SUBCLASS
      time: $ZEVENT_TIME_STRING
     vpath: $ZEVENT_VDEV_PATH
      pool: $ZEVENT_POOL
    EOF
    zed_notify "ZFS $ZEVENT_SUBCLASS error for $ZEVENT_POOL on $(hostname)" "$note"
    rv=$?
    rm -f "$note"
    exit "$rv"
  '';
in
{
  environment.systemPackages = [ pushover ];

  services.smartd = {
    enable = true;
    notifications.wall.enable = false;
    # Keeps when it alerted of a problem, and the drives' values it compares
    # with, across restarts
    extraOptions = [ "--savestates=/var/lib/smartd/" ];
    # Joined with the host's directives for the drives smartd finds. Reminds of
    # a problem that persists after 1, 2, 4, ... days. Also alerts of an HDD's
    # reallocated sectors as soon as their count changes. Sends a test alert
    # when it starts with notifications.test.
    defaults.autodetected = "-m <nomailer> -M exec ${smartdNotify} -M diminishing -R 5!"
      + lib.optionalString config.services.smartd.notifications.test " -M test";
  };
  systemd.services.smartd.serviceConfig.StateDirectory = "smartd";

  # ZED's own Pushover support takes the credentials in zed.rc, which is in the
  # Nix store. Its mail hook hands the subject and body to the queue instead,
  # but only sends with an address, which the queue ignores.
  services.zfs.zed.settings = {
    ZED_EMAIL_ADDR = "pushover";
    ZED_EMAIL_PROG = lib.getExe queue;
    ZED_EMAIL_OPTS = "'@SUBJECT@'";
    # Also of data errors ZFS couldn't correct
    ZED_NOTIFY_DATA = true;
  };
  environment.etc = lib.genAttrs [ "zfs/zed.d/io-notify.sh" "zfs/zed.d/checksum-notify.sh" ] (_: {
    source = zedDeviceErrorNotify;
  });
}

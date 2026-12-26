# Num Lock is on while a password is being typed (login screen, lock screen, sudo and the permission window)
# and goes back off afterwards. If it was already on, it is left alone.
{ config, lib, pkgs, ... }:
let
  numlock = pkgs.writeShellScriptBin "heap-numlock" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.ydotool pkgs.util-linux ]}
    export YDOTOOL_SOCKET=/run/ydotoold/socket
    flag=/tmp/heap-numlock-$(id -u)
    lit() { grep -qsx 1 /sys/class/leds/*numlock/brightness; }
    press() { ydotool key 69:1 69:0 >/dev/null 2>&1; }   # the Num Lock key itself
    case "$1" in
      start) lit || { press && : > "$flag"; } ;;
      end) if [ -e "$flag" ]; then rm -f "$flag"; lit && press; fi ;;
    esac
    exit 0
  '';

  # sudo and the permission window: on when they ask, off when the command starts or the asking gives up
  pam = pkgs.writeShellScript "heap-numlock-pam" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.util-linux ]}
    case "$PAM_TYPE" in
      auth)
        asker=$PPID
        # someone signed in from another computer is not at this keyboard
        tr '\0' '\n' < /proc/$asker/environ 2>/dev/null | grep -q '^SSH_CONNECTION=' && exit 0
        ${numlock}/bin/heap-numlock start
        setsid ${pkgs.bash}/bin/sh -c 'while [ -d /proc/$1 ]; do sleep 0.3; done; exec ${numlock}/bin/heap-numlock end' sh "$asker" \
          </dev/null >/dev/null 2>&1 & ;;
      open_session) ${numlock}/bin/heap-numlock end ;;
    esac
    exit 0
  '';

  hook = { order, type }: {
    inherit order;
    control = "optional";
    modulePath = "${config.security.pam.package}/lib/security/pam_exec.so";
    args = [ "quiet" "${pam}" ];
  };

  # the lock screen, with Num Lock around it; everything that locks runs "hyprlock"
  lock = pkgs.writeShellScriptBin "hyprlock" ''
    ${numlock}/bin/heap-numlock start
    ${pkgs.hyprlock}/bin/hyprlock "$@"
    status=$?
    ${numlock}/bin/heap-numlock end
    exit $status
  '';
in
{
  environment.systemPackages = [ numlock ];
  programs.hyprlock.package = lock;
  users.users.greeter.extraGroups = [ "ydotool" ];

  security.pam.services.sudo.rules = {
    auth.heap-numlock = hook { order = config.security.pam.services.sudo.rules.auth.unix.order - 10; type = "auth"; };
    session.heap-numlock = hook { order = 20000; type = "session"; };
  };
  security.pam.services.polkit-1.rules.auth.heap-numlock =
    hook { order = config.security.pam.services.polkit-1.rules.auth.unix.order - 10; type = "auth"; };
}

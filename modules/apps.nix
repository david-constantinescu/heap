{ pkgs, lib, ... }:
let
  file = ../local/removed.json;
  removed = if builtins.pathExists file then builtins.fromJSON (builtins.readFile file) else [ ];
  kept = lib.subtractLists removed (builtins.fromJSON (builtins.readFile ./preinstalled.json));
in {
  programs.firefox = { enable = lib.elem "firefox-devedition" kept; package = pkgs.firefox-devedition; };
  xdg.mime.defaultApplications = {
    "text/html" = "firefox-devedition.desktop";
    "x-scheme-handler/http" = "firefox-devedition.desktop";
    "x-scheme-handler/https" = "firefox-devedition.desktop";
    "application/pdf" = "org.gnome.Papers.desktop";
  };
  # open-source stand-ins for the Apple apps (preinstalled.json: Notes, Books, Reminders, Preview, Photos...).
  # Any of them can be uninstalled in the Store; local/removed.json remembers which.
  environment.systemPackages = map (name: pkgs.${name}) (lib.filter (name: name != "firefox-devedition") kept);
}

# NixOS module: `services.gazeta`.
#
#   imports = [ gazeta.nixosModules.default ];
#   services.gazeta = {
#     enable = true;
#     environmentFile = "/run/secrets/gazeta.env";
#     settings = {
#       public_url = "https://news.example.org";
#       settings.timezone = "Europe/Paris";
#       settings.panels.news.type = "news";
#     };
#   };
#
# `settings` is written to gazeta.toml. Keys under `settings.settings` are
# locked in the UI, so this file stays the source of truth.
self:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.gazeta;
  toml = pkgs.formats.toml { };
  configFile = toml.generate "gazeta.toml" (
    lib.recursiveUpdate {
      listen = "${cfg.address}:${toString cfg.port}";
      data_dir = cfg.dataDir;
    } cfg.settings
  );
in
{
  options.services.gazeta = {
    enable = lib.mkEnableOption "Gazeta, a self-hosted daily newspaper";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "gazeta.packages.\${system}.default";
      description = "The Gazeta package to run.";
    };

    address = lib.mkOption {
      type = lib.types.str;
      default = "0.0.0.0";
      description = "Address Gazeta listens on.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 8000;
      description = "Port Gazeta listens on.";
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/gazeta";
      description = "Folder for the database and your own themes.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "gazeta";
      description = "User Gazeta runs as. Created when left as `gazeta`.";
    };

    group = lib.mkOption {
      type = lib.types.str;
      default = "gazeta";
      description = "Group Gazeta runs as. Created when left as `gazeta`.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Open `port` in the firewall.";
    };

    settings = lib.mkOption {
      type = toml.type;
      default = { };
      example = lib.literalExpression ''
        {
          public_url = "https://news.example.org";
          settings = {
            timezone = "Europe/Paris";
            layout = [ "weather" "news" ];
            panels.news.type = "news";
          };
        }
      '';
      description = ''
        Contents of gazeta.toml (see gazeta.example.toml). Values under
        `settings` are locked in the UI. They end up in the Nix store, which
        everyone on the machine can read: put secrets in `environmentFile`.
      '';
    };

    environmentFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      example = "/run/secrets/gazeta.env";
      description = ''
        File with `GAZETA_*` variables kept out of the Nix store, such as
        `GAZETA_SETTINGS__READER__PASSWORD=...`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    users.users = lib.mkIf (cfg.user == "gazeta") {
      gazeta = {
        isSystemUser = true;
        group = cfg.group;
        home = cfg.dataDir;
      };
    };
    users.groups = lib.mkIf (cfg.group == "gazeta") { gazeta = { }; };

    systemd.tmpfiles.settings."10-gazeta".${cfg.dataDir}.d = {
      inherit (cfg) user group;
      mode = "0750";
    };

    systemd.services.gazeta = {
      description = "Gazeta, a daily newspaper";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      environment = {
        GAZETA_CONFIG = configFile;
        HOME = cfg.dataDir;
      };
      serviceConfig = {
        ExecStart = lib.getExe cfg.package;
        User = cfg.user;
        Group = cfg.group;
        EnvironmentFile = lib.mkIf (cfg.environmentFile != null) cfg.environmentFile;
        Restart = "on-failure";
        RestartSec = 5;
        UMask = "0027";

        # No MemoryDenyWriteExecute: Erlang compiles while it runs.
        ReadWritePaths = [ cfg.dataDir ];
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectHostname = true;
        ProtectClock = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectProc = "invisible";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        SystemCallArchitectures = "native";
      };
    };

    networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [ cfg.port ];
  };
}

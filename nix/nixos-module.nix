{
  config,
  lib,
  pkgs,
  packageDefault,
}:

let
  cfg = config.services.rainclash;
  package = cfg.package;
  bundleName = package.bundleName or "RainClash";
  servicePrefix = lib.toLower bundleName;
  environmentPrefix = lib.toUpper bundleName;
  jq = lib.getExe pkgs.jq;
  helper = "${package}/opt/${bundleName}/${bundleName}HelperService";
  core = "${package}/opt/${bundleName}/${bundleName}Core";
  manifest = "${package}/opt/${bundleName}/manifest.json";
  root = uid: "/var/lib/${servicePrefix}-helper-${toString uid}";
  state = uid: "${root uid}/state";
  current = uid: "${root uid}/bundles/current";

  helperService =
    user: spec:
    let
      uid = spec.uid;
      gid = spec.gid;
    in
    lib.nameValuePair "${servicePrefix}-helper-${toString uid}" {
      description = "RainClash network Helper for ${user}";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-pre.target" ];
      before = [ "network-pre.target" ];
      after = [
        "nftables.service"
        "iptables.service"
      ];
      path = with pkgs; [
        iptables
        nftables
      ];
      restartTriggers = [ manifest ];
      unitConfig = {
        StartLimitIntervalSec = 60;
        StartLimitBurst = 5;
      };
      serviceConfig = {
        Type = "notify";
        NotifyAccess = "main";
        User = user;
        Group = toString gid;
        ExecStart = "${current uid}/${bundleName}HelperService";
        Environment = [
          "${environmentPrefix}_HELPER_OWNER_UID=${toString uid}"
          "${environmentPrefix}_HELPER_OWNER_GID=${toString gid}"
          "STATE_DIRECTORY=${state uid}"
        ];
        AmbientCapabilities = [
          "CAP_NET_ADMIN"
          "CAP_NET_RAW"
        ];
        CapabilityBoundingSet = [
          "CAP_NET_ADMIN"
          "CAP_NET_RAW"
        ];
        NoNewPrivileges = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        ProtectSystem = "full";
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
          "AF_PACKET"
        ];
        RuntimeDirectory = "${servicePrefix}-helper-${toString uid}";
        RuntimeDirectoryMode = "0700";
        UMask = "0077";
        KillMode = "control-group";
        TimeoutStartSec = 15;
        TimeoutStopSec = 10;
        Restart = "on-failure";
        RestartSec = 5;
      };
    };

  installBundle =
    user: spec:
    let
      uid = spec.uid;
      gid = spec.gid;
      rootDir = root uid;
      bundles = "${rootDir}/bundles";
      stateDir = state uid;
    in
    ''
      if id -u ${lib.escapeShellArg user} >/dev/null 2>&1; then
        install -d -m 0755 -o root -g root ${rootDir} ${bundles}
        install -d -m 0700 -o ${toString uid} -g ${toString gid} ${stateDir}
        id="$(${jq} -er '[.coreSha256, .helperSha256] | join("-")' ${manifest})" \
          || { echo "RainClash bundle manifest is invalid" >&2; exit 1; }
        bundle="${bundles}/$id"
        install -d -m 0755 -o root -g root "$bundle"
        install -m 0555 -o root -g root ${helper} "$bundle/${bundleName}HelperService"
        install -m 0555 -o root -g root ${core} "$bundle/${bundleName}Core"
        install -m 0444 -o root -g root ${manifest} "$bundle/manifest.json"
        chmod 0555 "$bundle"
        ln -sfn "$id" ${bundles}/current
        for entry in "${bundles}"/*; do
          if [ -L "$entry" ] || [ "$entry" = "$bundle" ]; then
            continue
          fi
          chmod -R u+w "$entry"
          rm -rf "$entry"
        done
      fi
    '';
in
{
  options.services.rainclash = {
    enable = lib.mkEnableOption "RainClash";

    package = lib.mkOption {
      type = lib.types.package;
      default = packageDefault;
      description = "RainClash package to install.";
    };

    helperUsers = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            uid = lib.mkOption {
              type = lib.types.int;
              description = "Numeric UID of the Helper owner.";
            };
            gid = lib.mkOption {
              type = lib.types.int;
              description = "Numeric primary GID of the Helper owner.";
            };
          };
        }
      );
      default = { };
      example = {
        alice = {
          uid = 1000;
          gid = 100;
        };
      };
      description = ''
        Users that get a declarative RainClash Helper service. The UID and GID
        must match the NixOS account: the Helper runs as that user, listens on
        the owner socket under /run and checks its installed bundle under
        /var/lib/${servicePrefix}-helper-<uid>. A non-root UID and GID are required.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ package ];

    assertions = [
      {
        assertion = lib.all (spec: spec.uid > 0 && spec.gid > 0) (lib.attrValues cfg.helperUsers);
        message = "services.rainclash.helperUsers needs a non-root uid and gid.";
      }
      {
        assertion = lib.all (user: builtins.hasAttr user config.users.users) (
          lib.attrNames cfg.helperUsers
        );
        message = "services.rainclash.helperUsers references an undeclared NixOS user.";
      }
    ];

    systemd.services = lib.mapAttrs' helperService cfg.helperUsers;

    system.activationScripts.rainclashHelper = lib.mkIf (cfg.helperUsers != { }) {
      deps = [ "users" ];
      text = ''
        ${lib.concatStringsSep "\n" (lib.mapAttrsToList installBundle cfg.helperUsers)}
      '';
    };
  };
}

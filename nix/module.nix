self:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfgProg = config.programs.strata;
  cfgSvc = config.services.strata;

  system = pkgs.stdenv.hostPlatform.system;
  flakePkgs = self.packages.${system};

  mkEngine =
    {
      backend,
      cudaArchitectures,
      hipArchitectures,
      syclAot,
    }:
    if backend == "cuda" then
      [
        (flakePkgs.strata-engine-cuda.override {
          inherit cudaArchitectures;
        })
      ]
    else if backend == "hip" then
      [
        (flakePkgs.strata-engine-hip.override {
          inherit hipArchitectures;
        })
      ]
    else if backend == "sycl" then
      [
        (flakePkgs.strata-engine-sycl.override {
          inherit syclAot;
        })
      ]
    else
      [ ];

  mkCli =
    {
      backend,
      cudaArchitectures,
      hipArchitectures,
      syclAot,
      withMonitor,
    }:
    flakePkgs.strata-cli.override {
      inherit withMonitor;
      engines = mkEngine {
        inherit
          backend
          cudaArchitectures
          hipArchitectures
          syclAot
          ;
      };
    };

  mkDesktop =
    cli:
    flakePkgs.strata-desktop-no-engine.override {
      strata-cli = cli;
    };

  backendOption = lib.mkOption {
    type = lib.types.enum [
      "cuda"
      "hip"
      "sycl"
      "none"
    ];
    default = "cuda";
    description = ''
      GPU engine backend to build from source and bundle with Strata:
      - `"cuda"`: NVIDIA GPUs (CUDA 13, requires `allowUnfree = true`)
      - `"hip"`: AMD Radeon GPUs (ROCm / HIP)
      - `"sycl"`: Intel Arc GPUs (oneAPI DPC++ / SYCL, `x86_64-linux`, requires `allowUnfree = true`)
      - `"none"`: CLI/desktop without a Nix-built engine (use `strata launch` /
        `strata update` or `STRATA_COMPONENTS_DIR`)
    '';
  };

  syclAotOption = lib.mkOption {
    type = lib.types.str;
    default = "";
    example = "bmg-g21,bmg-g31";
    description = ''
      Optional Intel Arc AOT target device list when `backend = "sycl"` (e.g.
      `"bmg-g21,bmg-g31"` for Battlemage). Leave empty for universal SPIR-V JIT
      (works on both Alchemist A-series and Battlemage B-series).
    '';
  };

  cudaArchOption = lib.mkOption {
    type = lib.types.str;
    default = "75;86;89;120";
    example = "86";
    description = ''
      Semicolon-separated CUDA SM architectures to compile when `backend = "cuda"`.
      Set to your host's single architecture (e.g. `"86"` for RTX 3090, `"89"` for
      RTX 4090, `"120"` for RTX 5090) for significantly faster builds.
    '';
  };

  hipArchOption = lib.mkOption {
    type = lib.types.str;
    default = "gfx1100;gfx1201";
    example = "gfx1201";
    description = ''
      Semicolon-separated AMD GFX architectures to compile when `backend = "hip"`
      (e.g. `"gfx1100"` for RX 7900, `"gfx1201"` for RX 9070, `"gfx1151"` for Strix Halo).
    '';
  };

  serveArgs =
    [
      "serve"
      "--host"
      cfgSvc.host
      "--port"
      (toString cfgSvc.port)
    ]
    ++ lib.optionals (cfgSvc.configFile != null) [
      "--config"
      (toString cfgSvc.configFile)
    ]
    ++ lib.optionals (cfgSvc.profile != null) [
      "--profile"
      cfgSvc.profile
    ]
    ++ cfgSvc.extraArgs;
in
{
  options = {
    programs.strata = {
      enable = lib.mkEnableOption "Strata Terminal CLI and server";

      backend = backendOption;
      cudaArchitectures = cudaArchOption;
      hipArchitectures = hipArchOption;
      syclAot = syclAotOption;

      withMonitor = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Include Textual for `strata monitor`.";
      };

      package = lib.mkOption {
        type = lib.types.package;
        default = mkCli {
          inherit (cfgProg)
            backend
            cudaArchitectures
            hipArchitectures
            syclAot
            withMonitor
            ;
        };
        defaultText = lib.literalExpression "strata-cli configured with programs.strata.backend";
        description = "The Strata CLI package to install.";
      };

      desktop = {
        enable = lib.mkEnableOption "Strata Desktop application";

        package = lib.mkOption {
          type = lib.types.package;
          default = mkDesktop cfgProg.package;
          defaultText = lib.literalExpression "strata-desktop configured with programs.strata.package";
          description = "The Strata Desktop package to install.";
        };
      };
    };

    services.strata = {
      enable = lib.mkEnableOption "Strata local AI API server (systemd service)";

      backend = backendOption;
      cudaArchitectures = cudaArchOption;
      hipArchitectures = hipArchOption;
      syclAot = syclAotOption;

      package = lib.mkOption {
        type = lib.types.package;
        default = mkCli {
          inherit (cfgSvc)
            backend
            cudaArchitectures
            hipArchitectures
            syclAot
            ;
          withMonitor = false;
        };
        defaultText = lib.literalExpression "strata-cli configured with services.strata.backend";
        description = "The Strata package used by the systemd service.";
      };

      configFile = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        example = "/var/lib/strata/strata-qwen.json";
        description = "Path to a Strata model run config JSON file passed to `strata serve --config`.";
      };

      profile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "default";
        description = "Strata profile name passed to `strata serve --profile`.";
      };

      host = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Address for the Strata API server to listen on.";
      };

      port = lib.mkOption {
        type = lib.types.port;
        default = 8080;
        description = "TCP port for the Strata API server.";
      };

      dataDir = lib.mkOption {
        type = lib.types.str;
        default = "/var/lib/strata";
        description = "Home and state directory for the Strata service user.";
      };

      user = lib.mkOption {
        type = lib.types.str;
        default = "strata";
        description = "User account under which Strata runs.";
      };

      group = lib.mkOption {
        type = lib.types.str;
        default = "strata";
        description = "Group under which Strata runs.";
      };

      extraArgs = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Extra arguments appended to `strata serve`.";
      };

      environment = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Extra environment variables passed to the Strata service.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfgProg.enable {
      environment.systemPackages = [
        cfgProg.package
      ]
      ++ lib.optional cfgProg.desktop.enable cfgProg.desktop.package;
    })

    (lib.mkIf cfgSvc.enable {
      users.users.${cfgSvc.user} = lib.mkIf (cfgSvc.user == "strata") {
        isSystemUser = true;
        group = cfgSvc.group;
        home = cfgSvc.dataDir;
        createHome = true;
        extraGroups = [
          "video"
          "render"
        ];
      };

      users.groups.${cfgSvc.group} = lib.mkIf (cfgSvc.group == "strata") { };

      systemd.services.strata = {
        description = "Strata Local AI Server";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];

        environment = {
          HOME = cfgSvc.dataDir;
          XDG_DATA_HOME = "${cfgSvc.dataDir}/.local/share";
          XDG_CONFIG_HOME = "${cfgSvc.dataDir}/.config";
          XDG_CACHE_HOME = "${cfgSvc.dataDir}/.cache";
        }
        // cfgSvc.environment;

        serviceConfig = {
          Type = "simple";
          User = cfgSvc.user;
          Group = cfgSvc.group;
          SupplementaryGroups = [
            "video"
            "render"
          ];
          WorkingDirectory = cfgSvc.dataDir;
          StateDirectory = lib.mkIf (cfgSvc.dataDir == "/var/lib/strata") "strata";
          ExecStart = "${lib.getExe cfgSvc.package} ${lib.escapeShellArgs serveArgs}";
          Restart = "on-failure";
          RestartSec = 5;
        };
      };
    })
  ];
}

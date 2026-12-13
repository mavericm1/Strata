{
  description = "Strata — local AI, tuned to one model";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      forAllSystems =
        f:
        lib.genAttrs systems (
          system:
          let
            pkgs = import nixpkgs {
              inherit system;
              config.allowUnfree = true;
              config.cudaSupport = true;
            };
          in
          f { inherit system pkgs; }
        );

      mkPackages =
        pkgs:
        let
          isX86_64 = pkgs.stdenv.hostPlatform.system == "x86_64-linux";

          strata-engine-cuda = pkgs.callPackage ./nix/engine.nix {
            src = self;
            backend = "cuda";
            cudaPackages = pkgs.cudaPackages_13_0;
          };

          strata-engine-hip = pkgs.callPackage ./nix/engine.nix {
            src = self;
            backend = "hip";
          };

          strata-engine-sycl = pkgs.callPackage ./nix/engine.nix {
            src = self;
            backend = "sycl";
          };

          strata-cli = pkgs.callPackage ./nix/cli.nix {
            src = self;
          };

          strata-cuda = strata-cli.override {
            engines = [ strata-engine-cuda ];
          };

          strata-hip = strata-cli.override {
            engines = [ strata-engine-hip ];
          };

          strata-sycl = strata-cli.override {
            engines = [ strata-engine-sycl ];
          };

          strata-host = pkgs.callPackage ./nix/host.nix {
            src = self;
          };

          strata-desktop-no-engine = pkgs.callPackage ./nix/desktop.nix {
            src = self;
            inherit strata-cli strata-host;
          };

          strata-desktop-cuda = strata-desktop-no-engine.override {
            strata-cli = strata-cuda;
          };

          strata-desktop-hip = strata-desktop-no-engine.override {
            strata-cli = strata-hip;
          };

          strata-desktop-sycl = strata-desktop-no-engine.override {
            strata-cli = strata-sycl;
          };
        in
        {
          default = strata-cuda;
          strata = strata-cuda;
          inherit
            strata-cli
            strata-cuda
            strata-hip
            strata-engine-cuda
            strata-engine-hip
            strata-host
            strata-desktop-cuda
            strata-desktop-hip
            strata-desktop-no-engine
            ;
          strata-desktop = strata-desktop-cuda;
        }
        // lib.optionalAttrs isX86_64 {
          inherit
            strata-sycl
            strata-engine-sycl
            strata-desktop-sycl
            ;
        };
    in
    {
      packages = forAllSystems ({ pkgs, ... }: mkPackages pkgs);

      apps = forAllSystems (
        { system, ... }:
        let
          p = self.packages.${system};
        in
        {
          default = {
            type = "app";
            program = "${p.default}/bin/strata";
          };
          strata = {
            type = "app";
            program = "${p.default}/bin/strata";
          };
          strata-desktop = {
            type = "app";
            program = "${p.strata-desktop}/bin/strata-desktop";
          };
        }
      );

      overlays.default = _final: prev: mkPackages prev;

      nixosModules = {
        default = import ./nix/module.nix self;
        strata = import ./nix/module.nix self;
      };

      devShells = forAllSystems (
        { pkgs, ... }:
        let
          cudaPackages = pkgs.cudaPackages_13_0;
          cuda = cudaPackages.cudatoolkit;
          cudaStdenv = cudaPackages.backendStdenv;
        in
        {
          default = (pkgs.mkShell.override { stdenv = cudaStdenv; }) {
            packages = with pkgs; [
              python3
              cuda
              cmake
              ninja
              nodejs_24
            ];

            shellHook = ''
              export CUDA_HOME=${cuda}
              export CUDA_PATH=${cuda}
              export CUDAHOSTCXX=${cudaStdenv.cc}/bin/c++
              export LD_LIBRARY_PATH=/run/opengl-driver/lib:${
                pkgs.lib.makeLibraryPath [
                  cudaStdenv.cc.cc.lib
                  pkgs.zlib
                ]
              }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
            '';
          };

          hip = pkgs.mkShell {
            packages = with pkgs; [
              python3
              cmake
              ninja
              nodejs_24
              rocmPackages.clr
              rocmPackages.hipblas
              rocmPackages.rocblas
              rocmPackages.hipblaslt
              rocmPackages.llvm.clang
              rocmPackages.rocm-device-libs
              rocmPackages.rocminfo
            ];
          };
        }
        // lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
          sycl =
            let
              oneapi = pkgs.intel-oneapi-toolkit.override {
                components = [
                  "intel.oneapi.lin.dpcpp-cpp-compiler"
                  "intel.oneapi.lin.mkl.devel"
                ];
              };
            in
            pkgs.mkShell {
              packages = with pkgs; [
                python3
                cmake
                ninja
                nodejs_24
                oneapi
                level-zero
                patchelf
              ];

              shellHook = ''
                set +u
                source "${oneapi}/setvars.sh" >/dev/null 2>&1 || true
                set -u
              '';
            };
        }
      );
    };
}

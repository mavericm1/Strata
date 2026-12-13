{
  lib,
  pkgs,
  src,
  backend ? "cuda",
  version ? "0.1.79",
  cudaPackages ? pkgs.cudaPackages_13_0,
  cudaArchitectures ? "75;86;89;120",
  hipArchitectures ? "gfx1100;gfx1201",
  rocmPackages ? pkgs.rocmPackages,
  oneapiToolkit ? pkgs.intel-oneapi-toolkit.override {
    components = [
      "intel.oneapi.lin.dpcpp-cpp-compiler"
      "intel.oneapi.lin.mkl.devel"
    ];
  },
  syclAot ? "",
  buildVision ? true,
  portable ? true,
}:

assert lib.assertOneOf "backend" backend [ "cuda" "hip" "sycl" ];

let
  isCuda = backend == "cuda";
  isHip = backend == "hip";
  isSycl = backend == "sycl";

  stdenv = if isCuda then cudaPackages.backendStdenv else pkgs.stdenv;

  platform =
    if pkgs.stdenv.hostPlatform.system == "x86_64-linux" then
      "linux-x86_64"
    else if pkgs.stdenv.hostPlatform.system == "aarch64-linux" then
      "linux-aarch64"
    else
      throw "Unsupported Strata Linux platform: ${pkgs.stdenv.hostPlatform.system}";

  cudaArchList = lib.filter (a: a != "") (lib.splitString ";" cudaArchitectures);
  cudaLastArch = lib.last cudaArchList;
  cudaArchFlags =
    (lib.concatMapStringsSep ";" (a: "${a}-real") cudaArchList)
    + ";${cudaLastArch}-virtual";
  cudaManifestArchs =
    (map (a: "sm_${a}") cudaArchList) ++ [ "compute_${cudaLastArch}" ];

  hipArchList = lib.filter (a: a != "") (lib.splitString ";" hipArchitectures);
  syclArchList =
    if syclAot != "" then
      lib.filter (a: a != "") (lib.splitString "," syclAot)
    else
      [ "intel-arc" ];

  rocmMerged = pkgs.symlinkJoin {
    name = "strata-rocm-merged";
    paths = [
      rocmPackages.clr
      rocmPackages.hipblas
      rocmPackages.rocblas
      rocmPackages.hipblaslt
      rocmPackages.rocm-device-libs
      rocmPackages.rocminfo
    ];
  };

  componentDirName = "${version}-${platform}-${backend}";
  componentRelDir = "share/strata/components/engine/${componentDirName}";
  portableFlag = if portable then "ON" else "OFF";

  cudaMajor = cudaPackages.cudaMajorVersion;
  manifestArchsJson = builtins.toJSON (
    if isCuda then
      cudaManifestArchs
    else if isHip then
      hipArchList
    else
      syclArchList
  );
  minDriverJson = builtins.toJSON (
    if isCuda then
      { nvidia = if cudaMajor == "12" then "575.51" else "580.65"; }
    else
      { }
  );
  variant =
    if isCuda then
      "cuda${cudaMajor}"
    else if isHip then
      "rocm"
    else if syclAot != "" then
      "aot"
    else
      "jit";
in
stdenv.mkDerivation {
  pname = "strata-engine-${backend}";
  inherit version src;

  nativeBuildInputs = [
    pkgs.cmake
    pkgs.ninja
    pkgs.python3
    pkgs.addDriverRunpath
  ]
  ++ lib.optionals isCuda [
    cudaPackages.cudatoolkit
  ]
  ++ lib.optionals isHip [
    rocmPackages.llvm.clang
    rocmPackages.clr
  ]
  ++ lib.optionals isSycl [
    oneapiToolkit
    pkgs.patchelf
  ];

  buildInputs =
    lib.optionals isCuda [
      cudaPackages.cudatoolkit
    ]
    ++ lib.optionals isHip [
      rocmPackages.clr
      rocmPackages.hipblas
      rocmPackages.rocblas
      rocmPackages.hipblaslt
      rocmPackages.rocm-device-libs
    ]
    ++ lib.optionals isSycl [
      oneapiToolkit
      pkgs.level-zero
      pkgs.zlib
    ];

  dontUseCmakeConfigure = true;
  dontUseCmakeBuildDir = true;

  env =
    lib.optionalAttrs isCuda {
      CUDA_HOME = "${cudaPackages.cudatoolkit}";
      CUDA_PATH = "${cudaPackages.cudatoolkit}";
      CUDAHOSTCXX = "${stdenv.cc}/bin/c++";
    }
    // lib.optionalAttrs isHip {
      HIP_PLATFORM = "amd";
      HIP_COMPILER = "clang";
      HIP_RUNTIME = "rocclr";
      ROCM_PATH = "${rocmMerged}";
      HIP_PATH = "${rocmMerged}";
    };

  buildPhase = ''
    runHook preBuild

    ${lib.optionalString isCuda ''
      cmake -G Ninja -S engine -B build-engine \
        -DCMAKE_BUILD_TYPE=Release \
        -DSTRATA_ENABLE_CUDA=ON \
        -DSTRATA_BUILD_TESTS=OFF \
        -DSTRATA_NATIVE_EXPERTS=ON \
        -DSTRATA_PORTABLE=${portableFlag} \
        -DSTRATA_Q6K_EXPERTS=ON \
        -DSTRATA_BUILD_HY4_FLASH=ON \
        "-DCMAKE_CUDA_ARCHITECTURES=${cudaArchFlags}"
      cmake --build build-engine --target strata -j "$NIX_BUILD_CORES"

      ${lib.optionalString buildVision ''
        cmake -G Ninja -S terminal/tools/vision -B build-vision \
          -DCMAKE_BUILD_TYPE=Release \
          -DSTRATA_VISION_CUDA=ON \
          -DSTRATA_PORTABLE=${portableFlag} \
          "-DCMAKE_CUDA_ARCHITECTURES=${cudaArchFlags}"
        cmake --build build-vision --target strata-vision -j "$NIX_BUILD_CORES"
      ''}
    ''}

    ${lib.optionalString isHip ''
      HIP_DEFS=(
        "-DCMAKE_HIP_COMPILER=${rocmPackages.llvm.clang}/bin/clang++"
        "-DCMAKE_HIP_COMPILER_ROCM_ROOT=${rocmMerged}"
        "-DCMAKE_PREFIX_PATH=${rocmMerged}"
        "-DCMAKE_HIP_FLAGS=--rocm-path=${rocmMerged} --rocm-device-lib-path=${rocmPackages.rocm-device-libs}/amdgcn/bitcode"
      )

      cmake -G Ninja -S engine -B build-engine \
        -DCMAKE_BUILD_TYPE=Release \
        -DSTRATA_ENABLE_HIP=ON \
        -DSTRATA_ENABLE_CUDA=OFF \
        -DSTRATA_BUILD_TESTS=OFF \
        -DSTRATA_PORTABLE=${portableFlag} \
        "-DCMAKE_HIP_ARCHITECTURES=${hipArchitectures}" \
        "''${HIP_DEFS[@]}"
      cmake --build build-engine --target strata -j "$NIX_BUILD_CORES"

      ${lib.optionalString buildVision ''
        cmake -G Ninja -S terminal/tools/vision -B build-vision-cpu \
          -DCMAKE_BUILD_TYPE=Release \
          -DSTRATA_VISION_CUDA=OFF \
          -DSTRATA_PORTABLE=${portableFlag}
        cmake --build build-vision-cpu --target strata-vision -j "$NIX_BUILD_CORES"

        cmake -G Ninja -S terminal/tools/vision -B build-vision-hip \
          -DCMAKE_BUILD_TYPE=Release \
          -DSTRATA_VISION_HIP=ON \
          "-DSTRATA_VISION_HIP_ARCHS=${hipArchitectures}" \
          -DSTRATA_PORTABLE=${portableFlag} \
          "''${HIP_DEFS[@]}"
        cmake --build build-vision-hip --target strata-vision -j "$NIX_BUILD_CORES"
      ''}
    ''}

    ${lib.optionalString isSycl ''
      set +u
      source "${oneapiToolkit}/setvars.sh" >/dev/null 2>&1 || true
      set -u

      cmake -G Ninja -S engine/sycl -B build-engine \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER=icx \
        -DCMAKE_CXX_COMPILER=icpx \
        -DSTRATA_SYCL_PARITY=OFF \
        -DSTRATA_SYCL_IQ_DECODE_FAST=ON \
        ${lib.optionalString (syclAot != "") ''"-DSTRATA_SYCL_AOT=${syclAot}"''}
      cmake --build build-engine --target strata -j "$NIX_BUILD_CORES"

      ${lib.optionalString buildVision ''
        cmake -G Ninja -S terminal/tools/vision -B build-vision-cpu \
          -DCMAKE_BUILD_TYPE=Release \
          -DSTRATA_VISION_CUDA=OFF \
          -DSTRATA_PORTABLE=${portableFlag}
        cmake --build build-vision-cpu --target strata-vision -j "$NIX_BUILD_CORES"

        cmake -G Ninja -S terminal/tools/vision -B build-vision-sycl \
          -DCMAKE_BUILD_TYPE=Release \
          -DSTRATA_VISION_SYCL=ON \
          -DCMAKE_C_COMPILER=icx \
          -DCMAKE_CXX_COMPILER=icpx \
          -DSTRATA_PORTABLE=${portableFlag}
        cmake --build build-vision-sycl --target strata-vision -j "$NIX_BUILD_CORES"
      ''}
    ''}

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    compDir="$out/${componentRelDir}"
    mkdir -p "$compDir" "$out/bin"

    cp build-engine/strata "$compDir/strata"
    chmod +x "$compDir/strata"
    ln -s "$compDir/strata" "$out/bin/strata-engine"

    ${lib.optionalString (isCuda && buildVision) ''
      cp build-vision/bin/strata-vision "$compDir/strata-vision"
      chmod +x "$compDir/strata-vision"
      ln -s "$compDir/strata-vision" "$out/bin/strata-vision"
    ''}

    ${lib.optionalString (isHip && buildVision) ''
      cp build-vision-cpu/bin/strata-vision "$compDir/strata-vision"
      cp build-vision-hip/bin/strata-vision-hip "$compDir/strata-vision-hip"
      chmod +x "$compDir/strata-vision" "$compDir/strata-vision-hip"
      ln -s "$compDir/strata-vision" "$out/bin/strata-vision"
      ln -s "$compDir/strata-vision-hip" "$out/bin/strata-vision-hip"
    ''}

    ${lib.optionalString (isSycl && buildVision) ''
      cp build-vision-cpu/bin/strata-vision "$compDir/strata-vision"
      cp build-vision-sycl/bin/strata-vision-sycl "$compDir/strata-vision-sycl"
      chmod +x "$compDir/strata-vision" "$compDir/strata-vision-sycl"
      ln -s "$compDir/strata-vision" "$out/bin/strata-vision"
      ln -s "$compDir/strata-vision-sycl" "$out/bin/strata-vision-sycl"
    ''}

    cat > "$compDir/BUILD.json" <<EOF
    ${builtins.toJSON (
      {
        inherit version portable;
        source = "nix-flake";
        backend = backend;
        variant = variant;
        archs =
          if isCuda then
            cudaArchitectures
          else if isHip then
            hipArchList
          else
            syclArchList;
      }
      // lib.optionalAttrs (isCuda && buildVision) {
        vision_archs = cudaArchitectures;
      }
      // lib.optionalAttrs (isHip && buildVision) {
        vision = "gpu";
        vision_cpu = "strata-vision";
        vision_gpu = "strata-vision-hip";
        vision_archs = hipArchList;
      }
      // lib.optionalAttrs isSycl {
        sycl = "oneAPI DPC++ ${oneapiToolkit.version} (${if syclAot != "" then "AOT ${syclAot}" else "JIT from SPIR-V"})";
      }
    )}
    EOF

    runHook postInstall
  '';

  # Run addDriverRunpath and generate engine-component.json AFTER fixupPhase
  # (stripping / patchelf) so SHA-256 hashes and byte counts match the final
  # binaries in the Nix store.
  postFixup = ''
    compDir="$out/${componentRelDir}"

    ${lib.optionalString isSycl ''
      syclRpath="${oneapiToolkit}/compiler/latest/lib:${oneapiToolkit}/mkl/latest/lib:${lib.makeLibraryPath [ pkgs.level-zero pkgs.zlib ]}"
      for bin in "$compDir/strata" "$compDir/strata-vision-sycl"; do
        if [ -f "$bin" ]; then
          existing=$(patchelf --print-rpath "$bin" || true)
          patchelf --set-rpath "$syclRpath''${existing:+:$existing}" "$bin"
        fi
      done
    ''}

    for bin in "$compDir/strata" "$compDir/strata-vision" "$compDir/strata-vision-hip" "$compDir/strata-vision-sycl"; do
      if [ -f "$bin" ]; then
        addDriverRunpath "$bin"
      fi
    done

    python3 - "$compDir" <<'PY'
import hashlib, json, sys
from pathlib import Path

root = Path(sys.argv[1])
files = []
for p in sorted(root.rglob("*")):
    if not p.is_file() or p.name == "engine-component.json":
        continue
    rel = p.relative_to(root).as_posix()
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    files.append({"path": rel, "sha256": h.hexdigest(), "bytes": p.stat().st_size})

manifest = {
    "schema_version": 2,
    "id": "strata-engine",
    "name": "strata-engine",
    "version": "${version}",
    "platform": "${platform}",
    "backend": "${backend}",
    "variant": "${variant}",
    "archs": ${manifestArchsJson},
    "min_driver": ${minDriverJson},
    "build_id": "nix-${version}-${backend}-${variant}",
    "min_runtime": "${version}",
    "entrypoint": "strata",
    "files": files,
    "signature": None,
}
(root / "engine-component.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
PY
  '';

  passthru = {
    inherit backend componentDirName;
    componentsDir = "share/strata/components";
  };

  meta = {
    description = "Strata inference engine (${backend} backend)";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    platforms = if isSycl then [ "x86_64-linux" ] else [ "x86_64-linux" "aarch64-linux" ];
  };
}

# Ladybird at an upstream release, ahead of nixpkgs.
#
# Upstream tags a release about weekly; nixpkgs packages a snapshot of master
# that trails it by weeks (0-unstable-2026-11-01 when this was written). This
# keeps nixpkgs' recipe (dependencies, flags, Qt wrapping) and swaps in the
# release source, plus what that source needs that the snapshot did not.
#
# Update: set `version` to the newest tag on
# https://github.com/LadybirdBrowser/ladybird/releases, set `hash` of `src` and
# of `cargoDeps` to lib.fakeHash, and build; Nix prints the real ones, one per
# build. Then check that the pins marked "upstream pins" below still match the
# files they name. A replace-fail that no longer applies means upstream moved
# the code under it.
#
# The cost: nixpkgs' build comes from cache.nixos.org, this one compiles here.
#
# Evaluates to nixpkgs' own package wherever it is not the older one, and on
# macOS, where this build is untested. Delete this directory and its two
# callers (flake-modules/overlays.nix and packages.nix) once nixpkgs keeps up.
{ lib
, stdenv
, ladybird
, fetchFromGitHub
, fetchurl
, runCommand
, rustPlatform
, brotli
, dbus
, icu78
, libgbm
, libva
, libyuv
, pdfjs
, pipewire
}:

let
  version = "2026.52.0";

  src = fetchFromGitHub {
    # The version is in the name so that a new `version` with a stale `hash`
    # fails to fetch, rather than reusing the old source from the store.
    name = "ladybird-${version}-source";
    owner = "LadybirdBrowser";
    repo = "ladybird";
    tag = version;
    hash = "sha256-xs+kkL0tGsRSUFz1tdVlytdq0iuPBgpdmvKjC76+zXs=";
  };

  # The header-only math functions of LLVM libc, which AK and the Rust crates
  # compile against. Upstream pins a commit of main, since they are in no LLVM
  # release yet. Upstream pins: `version-string` in
  # Meta/CMake/vcpkg/overlay-ports/llvm-libc/vcpkg.json; the layout follows
  # the portfile.cmake beside it.
  llvmLibcRev = "e54169423e7ee5d8b41c2f1b6f7a59000c901ee0";
  llvmLibcHeaders = runCommand "llvm-libc-headers-${lib.substring 0 12 llvmLibcRev}"
    {
      src = fetchFromGitHub {
        name = "llvm-libc-${llvmLibcRev}-source";
        owner = "llvm";
        repo = "llvm-project";
        rev = llvmLibcRev;
        sparseCheckout = [ "libc" ];
        hash = "sha256-rYvY2rTNwA3Ovy3y/hI3nTp9v8kJbhxB2gseLcZ5vWA=";
      };
    } ''
    for directory in hdr include shared src/__support src/string/memory_utils; do
      mkdir -p "$out/include/llvm-libc/$(dirname "$directory")"
      cp -r "$src/libc/$directory" "$out/include/llvm-libc/$directory"
    done
    chmod -R u+w "$out"
    find "$out" -type f ! -name '*.h' -delete
    find "$out" -type d -empty -delete
  '';

  # The emoji font Ladybird ships as a resource on Linux. Upstream pins: the
  # revision and both SHA-256 in Meta/CMake/noto_emoji.cmake.
  notoEmojiRev = "8998f5dd683424a73e2314a8c1f1e359c19e8742";
  notoEmoji = name: sha256: fetchurl {
    url = "https://raw.githubusercontent.com/googlefonts/noto-emoji/${notoEmojiRev}/fonts/${name}";
    inherit sha256;
  };
  notoEmojiFont = notoEmoji "Noto-COLRv1.ttf" "0ae57fe58645638523ba35f388d93739d292539a9acb84df5700c81b1e1a28d2";
  notoEmojiLicense = notoEmoji "LICENSE" "6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2";

  released = ladybird.overrideAttrs (finalAttrs: old: {
    inherit version src;

    cargoDeps = rustPlatform.fetchCargoVendor {
      inherit (finalAttrs) pname version src;
      hash = "sha256-ggiGuLffzRge+DUTLIls3AtHmdi+6qf0UuySibX6ojI=";
    };

    # Replaces nixpkgs' postPatch rather than extending it: its PDF.js
    # substitution has nothing left to match in this source. The first four
    # steps are nixpkgs' own, carried over.
    postPatch = ''
      # A rustc newer than the one upstream pins can deprecate what this
      # source uses.
      substituteInPlace Meta/CMake/rust_crate.cmake \
        --replace-fail 'set(RUSTC_TARGET_FLAGS -Dwarnings ' 'set(RUSTC_TARGET_FLAGS '

      # Upstream suffixes its reduced FFmpeg build to coexist with a system
      # FFmpeg. Use nixpkgs' FFmpeg, which has those decoders and more.
      substituteInPlace Meta/CMake/check_for_dependencies.cmake \
        --replace-fail libavcodec-ladybird libavcodec \
        --replace-fail libavutil-ladybird libavutil \
        --replace-fail libswresample-ladybird libswresample

      perl -0pi -e \
        's/find_package\(ICU 78\.[0-9]+ EXACT REQUIRED COMPONENTS data i18n uc\)/find_package(ICU ${icu78.version} EXACT REQUIRED COMPONENTS data i18n uc)/ or die "ICU dependency not found\n"' \
        Meta/CMake/check_for_dependencies.cmake

      # Don't set absolute paths in RPATH
      substituteInPlace Meta/CMake/lagom_install_options.cmake \
        --replace-fail "\''${CMAKE_INSTALL_BINDIR}" "bin" \
        --replace-fail "\''${CMAKE_INSTALL_LIBDIR}" "lib"

      # Ladybird loads FFmpeg, libva and libgbm with dlopen() by soname, and
      # finds them through the runpath or the system's library directories. The
      # fixup phase strips runpath entries that no linked library needs, and
      # NixOS has no such directories, so name them by store path.
      substituteInPlace Meta/CMake/check_for_dependencies.cmake \
        --replace-fail \
          'set(LADYBIRD_BUNDLED_''${library}_SONAME "''${CMAKE_MATCH_1}")' \
          'cmake_path(GET library_file PARENT_PATH library_file_directory)
          set(LADYBIRD_BUNDLED_''${library}_SONAME "''${library_file_directory}/''${CMAKE_MATCH_1}")'
      substituteInPlace Libraries/LibMediaCodecs/VAAPI/VAAPIDisplay.cpp \
        --replace-fail '"libva-drm.so.2"' '"${lib.getLib libva}/lib/libva-drm.so.2"'
      substituteInPlace Libraries/LibGfx/GBMAllocation.cpp \
        --replace-fail '"libgbm.so.1"' '"${lib.getLib libgbm}/lib/libgbm.so.1"'

      # The PDF viewer, as upstream's vcpkg port of it (overlay-ports/pdfjs)
      # lays it out: its patch on top, and English as the only locale.
      # preConfigure points FindPDFJS.cmake at it.
      cp -r ${pdfjs}/share/pdf.js pdfjs
      chmod -R u+w pdfjs
      patch -d pdfjs -p1 < Meta/CMake/vcpkg/overlay-ports/pdfjs/0001-ladybird-embed.patch
      echo '{"en-us":"en-US/viewer.ftl"}' > pdfjs/web/locale/locale.json
    '';

    preConfigure = old.preConfigure + ''
      cmakeFlagsArray+=("-DPDFJS_DIR=$PWD/pdfjs")

      # With downloads off, the build takes the emoji font from the cache.
      mkdir -p build/Caches/NotoEmoji/${notoEmojiRev}
      cp ${notoEmojiFont} build/Caches/NotoEmoji/${notoEmojiRev}/Noto-COLRv1.ttf
      cp ${notoEmojiLicense} build/Caches/NotoEmoji/${notoEmojiRev}/LICENSE
    '';

    # brotli compresses the text of about:licenses.
    nativeBuildInputs = old.nativeBuildInputs ++ [ brotli ];

    buildInputs = map
      (input:
        # AK calls mi_thread_reseed_heaps(), which upstream's vcpkg port adds
        # to the mimalloc 2.2.7 that nixpkgs' recipe already pins.
        if input.pname or null == "mimalloc"
        then
          input.overrideAttrs
            (mimalloc: {
              patches = (mimalloc.patches or [ ]) ++ [
                "${src}/Meta/CMake/vcpkg/overlay-ports/mimalloc/reseed-heaps.diff"
              ];
            })
        else input)
      old.buildInputs
    ++ [
      dbus
      libva
      libyuv
      llvmLibcHeaders
      pipewire
    ];

    cmakeFlags = old.cmakeFlags ++ [
      # Makes the browser report the release it is, rather than a development build.
      (lib.cmakeFeature "LADYBIRD_VERSION" version)
      # The new name of ENABLE_CI_BASELINE_CPU, which nixpkgs' recipe still
      # passes. Without it the build targets the CPU of the machine it runs
      # on, and the result can crash on another host that pulls it from a cache.
      (lib.cmakeBool "LADYBIRD_BASELINE_CPU_TARGET" true)
    ];

    # Upstream renamed the binary from Ladybird, and its helpers with it.
    meta = old.meta // { mainProgram = "ladybird"; };
  });
in

if stdenv.hostPlatform.isLinux && lib.versionOlder ladybird.version version
then released
else ladybird

# Pub source builder for package:super_native_extensions, vendored unchanged from nixpkgs
# (pkgs/development/compilers/dart/package-source-builders/super_native_extensions at
# ffb3c9b700e759be2ef13237c9d8f953b32a1e46). MIT; see ../COPYING.nixpkgs.
#
# nix/package.nix passes every builder this app needs through customSourceBuilders,
# which take precedence over the ones in whatever nixpkgs builds the package.
# nixpkgs revises its own copies freely (26.05's sqlite3 builder patches a
# file that package:sqlite3 3.5 no longer has; newer ones fetch an extra
# library with no hash for our version), so relying on them would tie the
# package to one nixpkgs revision.

{
  lib,
  rustPlatform,
  pkg-config,
  at-spi2-atk,
  gdk-pixbuf,
  cairo,
  gtk3,
  writeText,
  stdenv,
}:

{ version, src, ... }:

let
  rustDep = rustPlatform.buildRustPackage {
    pname = "super_native_extensions-rs";
    inherit version src;

    unpackPhase = ''
      runHook preUnpack

      if [ -d $src/super_native_extensions ]; then
        cp -r $src/super_native_extensions ${src.name}
      else
        cp -r $src ${src.name}
      fi
      chmod -R u+w -- "$sourceRoot"

      runHook postUnpack
    '';

    sourceRoot = "${src.name}/rust";

    cargoHash =
      rec {
        _0_9_1 = _0_9_0-dev_6;
        _0_9_0-dev_6 = "sha256-1yJIbBxScmkCwy/e+/z2cYA8qQBfT0yoIBmOSPVd4h4=";
        _0_9_0-dev_5 = _0_8_22;
        _0_9_0-dev_3 = _0_8_22;
        _0_8_22 = "sha256-gYYoC3bGJrYY1uUHfqMv6pp4SK+P9fRoBsLtf34rsCg=";
        _0_8_24 = _0_8_22;
        _0_8_21 = _0_8_22;
        _0_8_20 = _0_8_22;
        _0_8_19 = _0_8_22;
        _0_8_18 = _0_8_22;
        _0_8_17 = _0_8_22;
      }
      .${"_" + (lib.replaceStrings [ "." ] [ "_" ] version)} or (throw ''
        Unsupported version of pub 'super_native_extensions': '${version}'
        Please add cargoHash to here. If the cargoHash
        is the same with existing versions, add an alias here.
      '');

    nativeBuildInputs = [ pkg-config ];

    buildInputs = [
      at-spi2-atk
      gdk-pixbuf
      cairo
      gtk3
    ];

    passthru.libraryPath = "lib/libsuper_native_extensions.so";
  };

  fakeCargokitCmake = writeText "FakeCargokit.cmake" ''
    function(apply_cargokit target manifest_dir lib_name any_symbol_name)
      target_link_libraries("''${target}" PRIVATE ${rustDep}/${rustDep.passthru.libraryPath})
      set("''${target}_cargokit_lib" ${rustDep}/${rustDep.passthru.libraryPath} PARENT_SCOPE)
    endfunction()
  '';

in
stdenv.mkDerivation {
  pname = "super_native_extensions";
  inherit version src;
  inherit (src) passthru;

  installPhase = ''
    runHook preInstall

    cp -r "$src" "$out"
    if [ -d $out/super_native_extensions ]; then
      pushd $out/super_native_extensions
    else
      pushd $out
    fi
    chmod +rwx cargokit/cmake/cargokit.cmake
    cp ${fakeCargokitCmake} cargokit/cmake/cargokit.cmake
    popd

    runHook postInstall
  '';
}

# Pub source builder for package:matrix, vendored unchanged from nixpkgs
# (pkgs/development/compilers/dart/package-source-builders/matrix at
# ffb3c9b700e759be2ef13237c9d8f953b32a1e46). MIT; see ../COPYING.nixpkgs.
#
# nix/package.nix passes every builder this app needs through customSourceBuilders,
# which take precedence over the ones in whatever nixpkgs builds the package.
# nixpkgs revises its own copies freely (26.05's sqlite3 builder patches a
# file that package:sqlite3 3.5 no longer has; newer ones fetch an extra
# library with no hash for our version), so relying on them would tie the
# package to one nixpkgs revision.

{
  stdenv,
  lib,
  writeScript,
  openssl,
}:

{ version, src, ... }:

stdenv.mkDerivation rec {
  pname = "matrix";
  inherit version src;
  inherit (src) passthru;

  setupHook = writeScript "${pname}-setup-hook" ''
    matrixFixupHook() {
      runtimeDependencies+=('${lib.getLib openssl}')
    }

    preFixupHooks+=(matrixFixupHook)
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p "$out"
    ln -s '${src}'/* "$out"

    runHook postInstall
  '';
}

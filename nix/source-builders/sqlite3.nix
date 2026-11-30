# Pub source builder for package:sqlite3, vendored unchanged from nixpkgs
# (pkgs/development/compilers/dart/package-source-builders/sqlite3 at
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
  sqlite,
}:

{ version, src, ... }:

stdenv.mkDerivation (finalAttrs: {
  pname = "sqlite3";
  inherit version src;
  inherit (src) passthru;

  setupHook = writeScript "${finalAttrs.pname}-setup-hook" ''
    sqliteFixupHook() {
      runtimeDependencies+=('${lib.getLib sqlite}')
    }

    preFixupHooks+=(sqliteFixupHook)
  '';

  postPatch =
    if lib.versionAtLeast version "3.5.0" then
      ''
        substituteInPlace lib/src/hook/compile/description.dart \
          --replace-fail "return fromGitHub(LibraryType.sqlite3);" "return LookupSystem('sqlite3');"
      ''
    else
      lib.optionalString (lib.versionAtLeast version "3.2.0") ''
        substituteInPlace lib/src/hook/description.dart \
          --replace-fail "return PrecompiledFromGithubAssets(LibraryType.sqlite3);" "return LookupSystem('sqlite3');"
      '';

  installPhase = ''
    runHook preInstall

    cp --recursive . "$out"

    runHook postInstall
  '';
})

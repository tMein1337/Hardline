# SPDX-FileCopyrightText: 2026 Mein1337
# SPDX-License-Identifier: AGPL-3.0-or-later

{
  description = "Hardline — an independent Flutter client for the Matrix protocol; reproducible NixOS build/run environment and a hermetic package.";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  # Binary cache, so consumers download the built app instead of recompiling
  # the Flutter app and the two Rust plugins. Nix applies this only to the
  # flake it is running (never to an input of another flake), only after the
  # caller agrees (--accept-flake-config or an interactive prompt), and only
  # for a caller in trusted-users; for anyone else it is ignored by design,
  # since a cache can serve arbitrary binaries. The NixOS module therefore
  # offers to add the cache to the system configuration (binaryCache.enable),
  # and NIX-PACKAGING.md gives the nix.conf lines for other systems.
  nixConfig = {
    extra-substituters = [ "https://hardline.cachix.org" ];
    extra-trusted-public-keys = [ "hardline.cachix.org-1:uT6o7En8gf05Q8TDpkEQcNPxlNAy74koJkuLUX3/WAQ=" ];
  };

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = f:
        nixpkgs.lib.genAttrs systems (system: f (import nixpkgs { inherit system; }));

      # The package, from whichever nixpkgs `pkgs` is (see nix/package.nix).
      hardlineFor = pkgs: import ./nix/package.nix {
        inherit pkgs;
        src = ./.;
        rev = self.rev or null;
        inherit (self) lastModifiedDate;
      };

      # Must match nixConfig above, which cannot refer to it (a flake's
      # nixConfig has to be a literal).
      binaryCache = {
        url = "https://hardline.cachix.org";
        publicKey = "hardline.cachix.org-1:uT6o7En8gf05Q8TDpkEQcNPxlNAy74koJkuLUX3/WAQ=";
      };
    in
    {
      packages = forAllSystems (pkgs: rec {
        hardline = hardlineFor pkgs;
        default = hardline;
      });

      # Builds Hardline against the consumer's own nixpkgs, so it shares their
      # system libraries instead of bringing a second set. That is a different
      # store path from `packages.*`, so it is built locally, not fetched from
      # the binary cache.
      overlays.default = final: prev: {
        hardline = hardlineFor final;
      };

      nixosModules.default = { config, lib, pkgs, ... }:
        let
          cfg = config.programs.hardline;
        in
        {
          options.programs.hardline = {
            enable = lib.mkEnableOption "Hardline, an independent Matrix client";

            package = lib.mkOption {
              type = lib.types.package;
              default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
              defaultText = lib.literalExpression "hardline.packages.\${pkgs.stdenv.hostPlatform.system}.default";
              example = lib.literalExpression "pkgs.hardline # with hardline.overlays.default";
              description = ''
                The Hardline package to install. The default is built against
                the nixpkgs in Hardline's flake.lock, or against yours if you
                set `inputs.hardline.inputs.nixpkgs.follows`; only the former
                is in the binary cache.
              '';
            };

            binaryCache.enable = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = ''
                Whether to add Hardline's binary cache (${binaryCache.url})
                and its public key to the system's Nix settings, so that the
                package is downloaded instead of built from source. A flake
                used as an input cannot do this for its consumer: Nix ignores
                the nixConfig of input flakes.
              '';
            };
          };

          config = lib.mkIf cfg.enable {
            environment.systemPackages = [ cfg.package ];

            nix.settings = lib.mkIf cfg.binaryCache.enable {
              substituters = [ binaryCache.url ];
              trusted-public-keys = [ binaryCache.publicKey ];
            };

            # hardware.graphics.enable is what populates /run/opengl-driver/lib,
            # which the wrapper bakes onto LD_LIBRARY_PATH; without it Hardline
            # starts but paints no window. Warn rather than block — a headless or
            # remote setup may still want the package present.
            warnings = lib.optional (!config.hardware.graphics.enable)
              "programs.hardline: hardware.graphics.enable is false — Hardline needs /run/opengl-driver/lib to render.";
          };
        };

      apps = forAllSystems (pkgs: rec {
        hardline = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.hardline}/bin/hardline";
        };
        default = hardline;
      });

      devShells = forAllSystems (pkgs:
        let
          lib = pkgs.lib;
          runtimeLibs = import ./nix/runtime-libs.nix pkgs;
        in
        {
          default = pkgs.mkShell {
            # pkg-config + the *dev* outputs of these libs let flutter_webrtc's
            # CMake resolve `pkg_check_modules(PULSE libpulse libpulse-simple)`
            # (-> HAVE_LIBPULSE) and gtk at configure time.
            #
            # NOTE: `flutter` here is intentionally taken from your ambient
            # environment (home-manager), not from nixpkgs. The hermetic
            # `packages.default` above instead uses Flutter 3.44 / Dart 3.12
            # from nixpkgs (nix/flutter/), which satisfies `sdk: ^3.12.2`.
            nativeBuildInputs = with pkgs; [ pkg-config rustup ];
            buildInputs = runtimeLibs;

            shellHook = ''
              # Two things go on LD_LIBRARY_PATH:
              #
              # 1. /run/opengl-driver/lib — NixOS exposes the GPU driver (mesa
              #    libEGL_mesa + gallium DRI) that matches the running kernel
              #    here. A dev-shell GUI app that can't find it gets an EGL
              #    dispatcher with NO driver behind it, so Flutter renders no
              #    frame; on Wayland a bufferless surface is never shown, so you
              #    get a live process but NO visible window. Must come first.
              #
              # 2. libwebrtc.so's DT_NEEDED libs (libgbm/libdrm/X11/glib/...),
              #    which aren't on NixOS' default search path. This is what fixes
              #    the "undefined reference to gbm_create_device / drmGetDevices2"
              #    link failure and resolves them at runtime (nix-ld reads
              #    LD_LIBRARY_PATH).
              export LD_LIBRARY_PATH="/run/opengl-driver/lib:${lib.makeLibraryPath runtimeLibs}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

              # NVIDIA's Wayland EGL plugins: same reason as in the package
              # wrapper (postFixup in nix/package.nix).
              export __EGL_EXTERNAL_PLATFORM_CONFIG_DIRS="''${__EGL_EXTERNAL_PLATFORM_CONFIG_DIRS:-/run/opengl-driver/share/egl/egl_external_platform.d}"

              # The app's own Rust plugin libs (e.g. libvodozemac_bindings_dart.so)
              # sit in the build bundle and are dlopen'd by bare name, but the
              # Flutter runner leaves the executable with no usable RUNPATH under
              # Nix — so put the bundle lib dirs on the path too. Nonexistent
              # before the first build (harmless). The hermetic package patches
              # rpaths instead; see NIX-PACKAGING.md.
              _root="$(git rev-parse --show-toplevel 2>/dev/null || echo "$PWD")"
              for _flavor in debug profile release; do
                export LD_LIBRARY_PATH="$_root/build/linux/x64/$_flavor/bundle/lib:$LD_LIBRARY_PATH"
              done

              # flutter_vodozemac and super_native_extensions compile Rust via
              # cargokit, which drives `rustup` directly (it calls
              # `rustup toolchain install` / `rustup target add`), so a bare
              # nixpkgs cargo/rustc will not do. Ensure a default toolchain
              # exists; install once, idempotently.
              if command -v rustup >/dev/null 2>&1 && ! rustup default >/dev/null 2>&1; then
                echo "Hardline devshell: no default Rust toolchain — installing stable (first run only)…"
                rustup default stable
              fi

              echo "Hardline devshell ready. Build/run with:  flutter run -d linux"
            '';
          };
        });
    };
}

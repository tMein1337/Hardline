# Hardline

A desktop client for [Matrix](https://matrix.org), written in Flutter. Chat,
spaces, end-to-end encryption, voice and video calls, and an always-on-top call
overlay. Runs on Windows, macOS and NixOS.

Hardline is an independent project and not affiliated with The Matrix.org
Foundation.

## Install

Download the latest version from the
[Releases page](https://github.com/tMein1337/Hardline/releases). On Windows and
macOS, Hardline keeps itself up to date from there.

### Windows

Run `hardline-<version>-windows-setup.exe` and follow the installer.

### macOS

Open `hardline-<version>-macos.dmg` and drag Hardline into Applications. The
app is not notarized, so macOS blocks the first launch: open it once, then
allow it under **System Settings → Privacy & Security → Open Anyway**.

### NixOS

Add the flake to your system configuration:

```nix
inputs.hardline.url = "github:tMein1337/Hardline";
```

```nix
imports = [ inputs.hardline.nixosModules.default ];
programs.hardline.enable = true;
```

Then run `sudo nixos-rebuild switch`. To try it without installing:

```
nix run github:tMein1337/Hardline
```

More on the flake (overlay, binary cache, other distros):
[`NIX-PACKAGING.md`](NIX-PACKAGING.md).

## More

- License: [AGPL-3.0-or-later](LICENSE), third-party licenses in
  [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)
- [Privacy](PRIVACY.md) · [Security](SECURITY.md) ·
  [Contributing](CONTRIBUTING.md)

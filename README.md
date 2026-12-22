# Hardline

A desktop client for [Matrix](https://matrix.org), written in Flutter. Chat,
spaces, end-to-end encryption, voice and video calls, and an always-on-top call
overlay. Runs on Windows, macOS and NixOS.

Hardline is an independent project and not affiliated with The Matrix.org
Foundation.

![A chat with a picture, a file and a link preview](docs/images/chat.webp)

| Overview | Calls | Appearance |
| :---: | :---: | :---: |
| ![The overview: running calls, mentions and new messages](docs/images/overview.webp) | ![A call with a shared screen](docs/images/call.webp) | ![Appearance settings: layout, themes, colors and a live preview](docs/images/settings.webp) |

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
[`docs/nix.md`](docs/nix.md).

### Web (on your own server)

For phones and other devices without a desktop app, Hardline also runs in
the browser, served from your own server:

1. Build it (`flutter build web --release`, see [`docs/web.md`](docs/web.md))
   or download `hardline-web` from a run of the Web workflow.
2. Copy the files to a web server with HTTPS, for example Caddy with
   `file_server`.
3. Open the address. On an iPhone: Safari → Share → **Add to Home Screen**.

Or run the Docker image `ghcr.io/tmein1337/hardline-web` behind your HTTPS
proxy, see [`docs/docker.md`](docs/docker.md).

Server setup, recommended headers and what works in the browser:
[`docs/web.md`](docs/web.md).

## More

- License: [AGPL-3.0-or-later](LICENSE), third-party licenses in
  [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)
- [Privacy](PRIVACY.md) · [Security](SECURITY.md) ·
  [Contributing](CONTRIBUTING.md)

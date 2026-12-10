# Install Latest Firefox Release on Debian 13 (Trixie)

This guide installs the latest rapid-release Firefox from Mozilla’s official APT repository.

## 1. Install Prerequisites

```bash
sudo apt update
sudo apt install wget gnupg
```

## 2. Import Mozilla’s Signing Key

```bash
sudo install -d -m 0755 /etc/apt/keyrings
wget -q https://packages.mozilla.org/apt/repo-signing-key.gpg -O- | sudo tee /etc/apt/keyrings/packages.mozilla.org.asc > /dev/null
```

Optional: verify the key fingerprint.

Mozilla’s documented fingerprint:

```text
35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3
```

Check it with:

```bash
gpg --show-keys /etc/apt/keyrings/packages.mozilla.org.asc
```

## 3. Add the Mozilla APT Repository

Debian 13 uses the `deb822` source format.

```bash
sudo tee /etc/apt/sources.list.d/mozilla.sources > /dev/null <<'EOF'
Types: deb
URIs: https://packages.mozilla.org/apt
Suites: mozilla
Components: main
Signed-By: /etc/apt/keyrings/packages.mozilla.org.asc
EOF
```

## 4. Prioritize Mozilla’s Repository

This ensures APT prefers Mozilla’s Firefox package over Debian’s `firefox-esr`.

```bash
sudo tee /etc/apt/preferences.d/mozilla > /dev/null <<'EOF'
Package: *
Pin: origin packages.mozilla.org
Pin-Priority: 1000
EOF
```

## 5. Install Firefox

```bash
sudo apt update
sudo apt install firefox
```

## 6. Verify the Installation

```bash
apt policy firefox
firefox --version
```

The `apt policy firefox` output should show the candidate coming from `packages.mozilla.org`.

## Optional: Remove Firefox ESR

If you already had Debian’s `firefox-esr` installed and no longer need it, you can remove it after installing the Mozilla Firefox package:

```bash
sudo apt remove firefox-esr
```

Do not use `purge` unless you intentionally want to remove configuration files.

## Alternative Installation Methods

- **Flatpak / Flathub** — sandboxed, but may have limitations with native messaging.
- **Snap** — automatic updates and channel choices, but adds another package manager.
- **Official tarball** — manual control, but you must manage updates yourself.

For most users, the Mozilla APT repository method above is the recommended approach.

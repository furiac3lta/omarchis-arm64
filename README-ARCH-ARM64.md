# Omarchy on Arch Linux ARM64

The normal `install.sh` is still the upstream Omarchy installer for x86_64
systems. For Arch Linux ARM on UTM or Apple Silicon, use:

```bash
cd ~/omarchy
chmod +x install-arch-arm64.sh
./install-arch-arm64.sh
```

This installer is best-effort and keeps the x86_64 installer intact.

It installs:

- Arch ARM64 packages available through `pacman`.
- Flathub and mapped Flatpak desktop apps when ARM builds exist.
- Omarchy configs, themes, icons, webapps, TUI launchers and menus.
- `wofi`/`rofi` menu fallback when Walker is unavailable.
- SDDM/Plymouth themes when supported.
- NPX wrappers such as `codex`, `gemini`, `copilot`, `opencode`,
  `playwright-cli`, `pi`, `ghui` and `claude`.

It intentionally skips x86-only, Omarchy-repo-only, AUR-only or hardware-specific
packages that do not have a reliable Arch ARM64 equivalent. Missing packages are
recorded in:

```text
~/.local/state/omarchy/arch-arm64-missing-packages.txt
```

Optional skip flags:

```bash
OMARCHY_ARCH_ARM64_SKIP_FLATPAKS=1 ./install-arch-arm64.sh
OMARCHY_ARCH_ARM64_SKIP_MISE=1 ./install-arch-arm64.sh
OMARCHY_ARCH_ARM64_SKIP_NPX=1 ./install-arch-arm64.sh
```

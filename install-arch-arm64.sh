#!/bin/bash

# Install an Omarchy-like desktop on Arch Linux ARM/aarch64.
# The upstream install.sh remains x86_64/Omarchy-ISO oriented.

set -euo pipefail

SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export OMARCHY_PATH="${OMARCHY_PATH:-$HOME/.local/share/omarchy}"
export PATH="$OMARCHY_PATH/bin:$HOME/.local/bin:$PATH"

LOG_FILE="${OMARCHY_ARCH_ARM64_LOG_FILE:-$HOME/.local/state/omarchy/arch-arm64-install.log}"
BACKUP_DIR="$HOME/.local/state/omarchy/arch-arm64-backup-$(date +%Y%m%d-%H%M%S)"
MISSING_PACKAGES_FILE="$HOME/.local/state/omarchy/arch-arm64-missing-packages.txt"

info() {
  printf '\033[32m%s\033[0m\n' "$*"
}

warn() {
  printf '\033[33m%s\033[0m\n' "$*" >&2
}

die() {
  printf '\033[31m%s\033[0m\n' "$*" >&2
  exit 1
}

run() {
  info "==> $*"
  "$@" 2>&1 | tee -a "$LOG_FILE"
}

require_arch_arm64() {
  [[ -f /etc/arch-release ]] || die "This installer is for Arch Linux ARM."
  [[ $(uname -m) == "aarch64" || $(uname -m) == "arm64" ]] || die "Expected aarch64/arm64, got $(uname -m)."
  ((EUID != 0)) || die "Run this as your normal user with sudo, not as root."
  command -v pacman >/dev/null 2>&1 || die "pacman is required."
}

copy_repo() {
  info "Copying Omarchy files to $OMARCHY_PATH"
  mkdir -p "$(dirname "$OMARCHY_PATH")" "$(dirname "$LOG_FILE")"

  if [[ "$(realpath "$SOURCE_DIR")" == "$(realpath -m "$OMARCHY_PATH")" ]]; then
    info "Source already is $OMARCHY_PATH; skipping copy."
    return 0
  fi

  if command -v rsync >/dev/null 2>&1; then
    rsync -a --delete \
      --exclude '.git' \
      --exclude '.DS_Store' \
      "$SOURCE_DIR/" "$OMARCHY_PATH/"
  else
    rm -rf "$OMARCHY_PATH"
    mkdir -p "$OMARCHY_PATH"
    cp -a "$SOURCE_DIR/." "$OMARCHY_PATH/"
    rm -rf "$OMARCHY_PATH/.git" "$OMARCHY_PATH/.DS_Store"
  fi
}

pacman_install_available_packages() {
  local package_file="$OMARCHY_PATH/install/arch-arm64/omarchy-arch-arm64.packages"
  [[ -f $package_file ]] || die "Missing package list: $package_file"

  mapfile -t requested < <(grep -Ev '^\s*(#|$)' "$package_file")

  local available=()
  local missing=()
  local mapped
  for pkg in "${requested[@]}"; do
    mapped="$(omarchy-arch-arm64-map-package "$pkg" pacman)"
    if [[ -z $mapped ]]; then
      missing+=("$pkg")
      continue
    fi

    if pacman -Si "$mapped" >/dev/null 2>&1; then
      available+=("$mapped")
    elif pacman -Sgq "$mapped" >/dev/null 2>&1; then
      available+=("$mapped")
    else
      missing+=("$pkg")
    fi
  done

  printf '%s\n' "${missing[@]}" >"$MISSING_PACKAGES_FILE"

  run sudo pacman -Syu --noconfirm
  if ((${#available[@]})); then
    run sudo pacman -S --noconfirm --needed "${available[@]}"
  fi

  if ((${#missing[@]})); then
    warn "Some Omarchy x86/AUR packages are unavailable on Arch ARM64."
    warn "Saved missing package names to $MISSING_PACKAGES_FILE"
  fi
}

setup_flatpak() {
  if ! command -v flatpak >/dev/null 2>&1; then
    warn "flatpak is not installed; skipping Flathub setup."
    return 0
  fi

  run sudo flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
}

install_default_flatpaks() {
  [[ ${OMARCHY_ARCH_ARM64_SKIP_FLATPAKS:-0} == 1 ]] && return 0
  command -v flatpak >/dev/null 2>&1 || return 0

  local map_file="$OMARCHY_PATH/install/arch-arm64/package-map.tsv"
  [[ -f $map_file ]] || return 0

  mapfile -t app_ids < <(awk -F '\t' '$2 == "flatpak" { print $3 }' "$map_file" | sort -u)
  for app_id in "${app_ids[@]}"; do
    run flatpak install -y flathub "$app_id" || warn "Could not install Flatpak app: $app_id"
  done
}

install_mise_and_node() {
  [[ ${OMARCHY_ARCH_ARM64_SKIP_MISE:-0} == 1 ]] && return 0

  if ! command -v mise >/dev/null 2>&1; then
    info "Installing mise"
    curl https://mise.run | sh 2>&1 | tee -a "$LOG_FILE"
    export PATH="$HOME/.local/bin:$PATH"
  fi

  if command -v mise >/dev/null 2>&1; then
    mkdir -p "$HOME/Work" "$HOME/Work/tries"
    cat >"$HOME/Work/.mise.toml" <<'EOF'
[env]
_.path = "{{ cwd }}/bin"
EOF
    mise trust "$HOME/Work/.mise.toml" || true
    mise use -g node@latest 2>&1 | tee -a "$LOG_FILE" || warn "Could not install node@latest through mise."
  fi
}

backup_path() {
  local path="$1"
  [[ -e $path || -L $path ]] || return 0

  local rel="${path#$HOME/}"
  mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
  mv "$path" "$BACKUP_DIR/$rel"
}

install_user_configs() {
  info "Installing Omarchy configs"
  mkdir -p "$HOME/.config" "$HOME/.local/state/omarchy" "$HOME/.local/bin"

  for entry in "$OMARCHY_PATH"/config/*; do
    [[ -e $entry ]] || continue
    backup_path "$HOME/.config/$(basename "$entry")"
  done

  cp -a "$OMARCHY_PATH"/config/. "$HOME/.config/"

  backup_path "$HOME/.bashrc"
  cp "$OMARCHY_PATH/default/bashrc" "$HOME/.bashrc"

  ln -sfn "$OMARCHY_PATH/bin/omarchy" "$HOME/.local/bin/omarchy"
  ln -sfn "$OMARCHY_PATH/bin/omarchy-arch-arm64-fix-utm-logitech-keys" "$HOME/.local/bin/omarchy-arch-arm64-fix-utm-logitech-keys"
  ln -sfn "$OMARCHY_PATH/bin/omarchy-arch-arm64-fix-visuals" "$HOME/.local/bin/omarchy-arch-arm64-fix-visuals"
}

configure_arm64_desktop_safety() {
  info "Applying ARM64 desktop compatibility defaults"

  mkdir -p \
    "$HOME/.config/alacritty" \
    "$HOME/.config/gtk-3.0" \
    "$HOME/.config/gtk-4.0" \
    "$HOME/.config/hypr" \
    "$HOME/.icons/default" \
    "$HOME/.local/state/omarchy/toggles/hypr"

  touch "$HOME/.local/state/omarchy/toggles/hypr/empty.conf"

  cat >"$HOME/.icons/default/index.theme" <<'EOF'
[Icon Theme]
Inherits=Adwaita
EOF

  cat >"$HOME/.config/gtk-3.0/settings.ini" <<'EOF'
[Settings]
gtk-cursor-theme-name=Adwaita
gtk-cursor-theme-size=24
EOF

  cat >"$HOME/.config/gtk-4.0/settings.ini" <<'EOF'
[Settings]
gtk-cursor-theme-name=Adwaita
gtk-cursor-theme-size=24
EOF

  cat >"$HOME/.config/alacritty/alacritty.toml" <<'EOF'
[font]
size = 12

[colors.primary]
background = "#111111"
foreground = "#eeeeee"

[colors.cursor]
text = "#111111"
cursor = "#eeeeee"
EOF

  grep -qxF 'env = XCURSOR_THEME,Adwaita' "$HOME/.config/hypr/envs.conf" 2>/dev/null || \
    echo 'env = XCURSOR_THEME,Adwaita' >>"$HOME/.config/hypr/envs.conf"
  grep -qxF 'env = XCURSOR_SIZE,24' "$HOME/.config/hypr/envs.conf" 2>/dev/null || \
    echo 'env = XCURSOR_SIZE,24' >>"$HOME/.config/hypr/envs.conf"
  grep -qxF 'exec-once = hyprctl setcursor Adwaita 24' "$HOME/.config/hypr/autostart.conf" 2>/dev/null || \
    echo 'exec-once = hyprctl setcursor Adwaita 24' >>"$HOME/.config/hypr/autostart.conf"

  command -v hyprctl >/dev/null 2>&1 && hyprctl setcursor Adwaita 24 >/dev/null 2>&1 || true
}

install_applications() {
  info "Installing launchers, icons, web apps and TUIs"

  OMARCHY_PATH="$OMARCHY_PATH" PATH="$OMARCHY_PATH/bin:$PATH" \
    "$OMARCHY_PATH/bin/omarchy-refresh-applications" 2>&1 | tee -a "$LOG_FILE" || warn "Application refresh had non-critical failures."

  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$HOME/.local/share/applications" || true
}

install_theme() {
  info "Applying Tokyo Night theme"

  local current="$HOME/.config/omarchy/current"
  local next="$current/next-theme"

  mkdir -p "$HOME/.config/omarchy/themes" "$current"
  rm -rf "$next" "$current/theme"
  mkdir -p "$next"
  cp -a "$OMARCHY_PATH/themes/tokyo-night/." "$next/"

  if [[ -x $OMARCHY_PATH/bin/omarchy-theme-set-templates ]]; then
    OMARCHY_PATH="$OMARCHY_PATH" "$OMARCHY_PATH/bin/omarchy-theme-set-templates"
  fi

  mv "$next" "$current/theme"
  echo "tokyo-night" >"$current/theme.name"

  local first_background
  first_background="$(find "$current/theme/backgrounds" -maxdepth 1 -type f 2>/dev/null | sort | head -1 || true)"
  [[ -n $first_background ]] && ln -sfn "$first_background" "$current/background"

  mkdir -p "$HOME/.config/btop/themes" "$HOME/.config/mako"
  ln -sfn "$current/theme/btop.theme" "$HOME/.config/btop/themes/current.theme"
  ln -sfn "$current/theme/mako.ini" "$HOME/.config/mako/config"

  run sudo mkdir -p /etc/chromium/policies/managed /etc/brave/policies/managed
  run sudo chmod a+rw /etc/chromium/policies/managed /etc/brave/policies/managed
}

install_npx_wrappers() {
  [[ ${OMARCHY_ARCH_ARM64_SKIP_NPX:-0} == 1 ]] && return 0

  if [[ -x $OMARCHY_PATH/bin/omarchy-npx-install ]]; then
    info "Installing NPX wrappers"
    OMARCHY_PATH="$OMARCHY_PATH" PATH="$OMARCHY_PATH/bin:$HOME/.local/bin:$PATH" bash "$OMARCHY_PATH/install/packaging/npx.sh" 2>&1 | tee -a "$LOG_FILE" || true
    OMARCHY_PATH="$OMARCHY_PATH" PATH="$OMARCHY_PATH/bin:$HOME/.local/bin:$PATH" "$OMARCHY_PATH/bin/omarchy-npx-install" @anthropic-ai/claude-code claude 2>&1 | tee -a "$LOG_FILE" || true
  fi
}

install_login_themes() {
  info "Installing login/boot themes when supported"

  if [[ -d /usr/share/sddm/themes && -d $OMARCHY_PATH/default/sddm/omarchy ]]; then
    run sudo rm -rf /usr/share/sddm/themes/omarchy
    run sudo cp -a "$OMARCHY_PATH/default/sddm/omarchy" /usr/share/sddm/themes/omarchy
  fi

  if [[ ${OMARCHY_ARCH_ARM64_ENABLE_PLYMOUTH:-0} == 1 ]] && command -v plymouth-set-default-theme >/dev/null 2>&1 && [[ -d $OMARCHY_PATH/default/plymouth ]]; then
    run sudo mkdir -p /usr/share/plymouth/themes/omarchy
    run sudo cp -a "$OMARCHY_PATH/default/plymouth/." /usr/share/plymouth/themes/omarchy/
    run sudo plymouth-set-default-theme omarchy || true
    command -v mkinitcpio >/dev/null 2>&1 && run sudo mkinitcpio -P || true
  else
    info "Skipping Plymouth on ARM64. Set OMARCHY_ARCH_ARM64_ENABLE_PLYMOUTH=1 to enable it."
  fi
}

install_session() {
  info "Installing Omarchy Wayland session"

  local session_src="$OMARCHY_PATH/default/wayland-sessions/omarchy.desktop"
  local local_session_dir="/usr/local/share/wayland-sessions"
  local system_session_dir="/usr/share/wayland-sessions"
  run sudo mkdir -p "$local_session_dir" "$system_session_dir"

  local tmp
  tmp="$(mktemp)"
  if command -v uwsm >/dev/null 2>&1; then
    cp "$session_src" "$tmp"
  else
    sed 's|^Name=.*|Name=Omarchy (Hyprland ARM64)|; s|^Comment=.*|Comment=Omarchy Hyprland session for Arch ARM64|; s|^Exec=.*|Exec=Hyprland|; s|^TryExec=.*|TryExec=Hyprland|' "$session_src" >"$tmp"
  fi

  run sudo install -m 0644 "$tmp" "$local_session_dir/omarchy.desktop"
  run sudo install -m 0644 "$tmp" "$system_session_dir/omarchy.desktop"
  rm -f "$tmp"
}

install_compat_shims() {
  info "Installing compatibility shims when needed"

  if ! command -v uwsm-app >/dev/null 2>&1; then
    local uwsm_app_shim
    uwsm_app_shim="$(mktemp)"
    cat >"$uwsm_app_shim" <<'EOF'
#!/bin/sh
if [ "$1" = "--" ]; then
  shift
fi
exec "$@"
EOF
    run sudo install -m 0755 "$uwsm_app_shim" /usr/local/bin/uwsm-app
    rm -f "$uwsm_app_shim"
  fi

  if ! command -v xdg-terminal-exec >/dev/null 2>&1; then
    local terminal_shim
    terminal_shim="$(mktemp)"
    cat >"$terminal_shim" <<'EOF'
#!/bin/sh
while [ "$#" -gt 0 ]; do
  case "$1" in
    --app-id=*|--title=*) shift ;;
    --dir=*) cd "${1#--dir=}" 2>/dev/null || true; shift ;;
    -e) shift; exec alacritty -e "$@" ;;
    *) break ;;
  esac
done
exec alacritty "$@"
EOF
    run sudo install -m 0755 "$terminal_shim" /usr/local/bin/xdg-terminal-exec
    rm -f "$terminal_shim"
  fi
}

enable_services() {
  info "Enabling common services"

  systemctl --user daemon-reload >/dev/null 2>&1 || true
  systemctl list-unit-files sddm.service >/dev/null 2>&1 && run sudo systemctl enable sddm.service || true
  systemctl list-unit-files NetworkManager.service >/dev/null 2>&1 && run sudo systemctl enable --now NetworkManager.service || true
  systemctl list-unit-files bluetooth.service >/dev/null 2>&1 && run sudo systemctl enable --now bluetooth.service || true
  systemctl list-unit-files docker.service >/dev/null 2>&1 && run sudo systemctl enable --now docker.service || true
}

install_mime_defaults() {
  info "Applying MIME defaults and branding"

  OMARCHY_PATH="$OMARCHY_PATH" PATH="$OMARCHY_PATH/bin:$PATH" bash "$OMARCHY_PATH/install/config/mimetypes.sh" 2>&1 | tee -a "$LOG_FILE" || true
  OMARCHY_PATH="$OMARCHY_PATH" PATH="$OMARCHY_PATH/bin:$PATH" bash "$OMARCHY_PATH/install/config/branding.sh" 2>&1 | tee -a "$LOG_FILE" || true
}

print_done() {
  info "Omarchy Arch ARM64 installation finished."
  echo
  echo "Backup directory: $BACKUP_DIR"
  echo "Log file: $LOG_FILE"
  echo "Missing packages: $MISSING_PACKAGES_FILE"
  echo
  echo "Reboot and choose the Omarchy session on the login screen."
}

main() {
  require_arch_arm64
  mkdir -p "$(dirname "$LOG_FILE")"
  : >"$LOG_FILE"

  copy_repo
  pacman_install_available_packages
  setup_flatpak
  install_default_flatpaks
  install_mise_and_node
  install_user_configs
  configure_arm64_desktop_safety
  install_compat_shims
  install_applications
  install_theme
  install_npx_wrappers
  install_login_themes
  install_session
  install_mime_defaults
  enable_services
  print_done
}

main "$@"

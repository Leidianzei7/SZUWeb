#!/bin/sh
set -eu
app_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
share_dir="${XDG_DATA_HOME:-$HOME/.local/share}"
mkdir -p "$share_dir/applications" "$share_dir/icons/hicolor/256x256/apps"
# Escape Exec's quoted argument, then escape backslashes in the desktop-entry value.
quoted=$(printf %s "$app_dir/SZUWeb" | sed 's/[\\"$`]/\\&/g; s/%/%%/g; s/\\/\\\\/g')
install -m 644 "$app_dir/SZUWeb.png" "$share_dir/icons/hicolor/256x256/apps/SZUWeb.png"
cat > "$share_dir/applications/SZUWeb.desktop" <<ENTRY
[Desktop Entry]
Type=Application
Name=SZUWeb
Comment=深圳大学校园网自动认证
Exec="$quoted"
Icon=SZUWeb
Terminal=false
Categories=Network;Utility;
StartupWMClass=SZUWeb
ENTRY
printf '%s\n' '已添加到当前用户的应用菜单。'

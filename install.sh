#!/usr/bin/env bash
#
# Install the translator into the Omarchy shell.
#
#   ./install.sh              symlink this folder into ~/.config/omarchy/plugins,
#                             enable it and bind SUPER + ALT + T
#   ./install.sh --copy       copy instead of symlinking (no .git, no tests)
#   ./install.sh --bar        also put its button on the bar
#   ./install.sh --no-bind    leave the Hyprland bindings alone
#   ./install.sh --deps       install translate-shell and wl-clipboard first
#   ./install.sh --uninstall  undo all of the above

set -euo pipefail

id="saksham.translator"
key="SUPER + ALT + T"
src=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
plugins_dir="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins"
dest="$plugins_dir/$id"
shell_json="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/shell.json"
bindings="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/bindings.lua"
bind_line="o.bind(\"$key\", \"Translator\", { panel = \"$id\" })"

mode=link bar=false bind=true deps=false uninstall=false
for arg in "$@"; do
  case $arg in
    --copy) mode=copy ;;
    --bar) bar=true ;;
    --no-bind) bind=false ;;
    --deps) deps=true ;;
    --uninstall) uninstall=true ;;
    -h|--help) sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

say() { printf '\033[1m%s\033[0m\n' "$*"; }
warn() { printf '\033[33m%s\033[0m\n' "$*" >&2; }

backup() {
  local file=$1
  [[ -e $file ]] && cp -- "$file" "$file.bak.$(date +%s)"
}

# Rewrites shell.json through jq, keeping a backup; the shell reloads it on save.
edit_shell_json() {
  local filter=$1 tmp
  [[ -f $shell_json ]] || return 1
  tmp=$(mktemp)
  if jq --arg id "$id" "$filter" "$shell_json" >"$tmp"; then
    if ! cmp -s "$tmp" "$shell_json"; then
      backup "$shell_json"
      cat "$tmp" >"$shell_json"
    fi
    rm -f -- "$tmp"
  else
    rm -f -- "$tmp"
    return 1
  fi
}

reload_hyprland() {
  command -v hyprctl >/dev/null || return 0
  hyprctl reload >/dev/null || true
  local errors
  errors=$(hyprctl configerrors 2>/dev/null || true)
  if [[ -n ${errors//[[:space:]]/} ]]; then
    warn "Hyprland reports config errors:"
    printf '%s\n' "$errors" >&2
  fi
}

if [[ $uninstall == true ]]; then
  say "Removing $id"
  if [[ -L $dest || -d $dest ]]; then rm -rf -- "$dest"; fi
  edit_shell_json '
    if (.plugins | type) == "array" then .plugins |= map(select(.id != $id)) else . end
    | if (.bar.layout | type) == "object" then .bar.layout |= map_values(map(select((type == "object" and .id == $id) or . == $id | not))) else . end
  ' || true
  if [[ -f $bindings ]] && grep -qF "{ panel = \"$id\" }" "$bindings"; then
    backup "$bindings"
    grep -vF "{ panel = \"$id\" }" "$bindings" | grep -vF -- "-- Translator popup (omarchy-translator)" >"$bindings.tmp" || true
    cat "$bindings.tmp" >"$bindings" && rm -f -- "$bindings.tmp"
    reload_hyprland
  fi
  say "Done."
  exit 0
fi

if [[ $deps == true ]]; then
  say "Installing dependencies"
  omarchy pkg add translate-shell wl-clipboard
fi

for tool in wl-copy wl-paste; do
  command -v "$tool" >/dev/null || warn "Missing $tool: install it with  omarchy pkg add wl-clipboard"
done
command -v trans >/dev/null || warn "Missing translate-shell: install it with  omarchy pkg add translate-shell  (or rerun with --deps)"

say "Checking the plugin"
omarchy plugin validate "$src"

# A shell that has already shown the popup keeps serving its cached copy of
# the QML, even across a plugin reload; only a shell restart picks up new code.
upgrade=false
[[ -e $dest || -L $dest ]] && upgrade=true

say "Installing into $dest"
mkdir -p -- "$plugins_dir"
if [[ -L $dest ]]; then
  rm -f -- "$dest"
elif [[ -e $dest ]]; then
  if [[ $(jq -r '.id // empty' "$dest/manifest.json" 2>/dev/null) == "$id" ]]; then
    # An earlier copied install of this plugin: replace it.
    rm -rf -- "$dest"
  else
    # Something else at this path. Move it out of the plugins folder, where
    # a second copy would be scanned as a plugin too.
    aside="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-translator/replaced-$(date +%s)"
    mkdir -p -- "$(dirname -- "$aside")"
    mv -- "$dest" "$aside"
    warn "Moved what was at $dest to $aside"
  fi
fi
if [[ $mode == link ]]; then
  ln -s -- "$src" "$dest"
else
  mkdir -p -- "$dest"
  tar -C "$src" --exclude=.git --exclude=tests --exclude='*.png' -cf - . | tar -C "$dest" -xf -
fi

say "Enabling it"
omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
if [[ $bar == true ]]; then
  omarchy bar put "$id"
elif ! edit_shell_json '
    .plugins = ((.plugins // []) | if any(.[]; .id == $id) then . else . + [{id: $id}] end)
  '; then
  warn "Couldn't add $id to $shell_json; enable it with: omarchy plugin enable $id"
fi

if [[ $bind == true ]]; then
  if [[ ! -f $bindings ]]; then
    warn "No $bindings; add this binding yourself: $bind_line"
  elif grep -qF "{ panel = \"$id\" }" "$bindings"; then
    say "Keybinding already present"
  else
    say "Binding $key"
    backup "$bindings"
    printf '\n-- Translator popup (omarchy-translator)\n%s\n' "$bind_line" >>"$bindings"
    reload_hyprland
  fi
fi

say "Installed. Press $key to translate."
if [[ $upgrade == true ]]; then
  warn "If the shell already ran an older version, restart it to load this one: omarchy restart shell"
fi

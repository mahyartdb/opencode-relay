#!/usr/bin/env bash
set -euo pipefail

# Installer for opencode-relay: clones the repository, builds it, and adds it
# to the OpenCode config.

REPO="${OPENCODE_RELAY_REPO:-https://github.com/mahyartdb/opencode-relay.git}"
INSTALL_DIR="${OPENCODE_RELAY_HOME:-$HOME/.local/share/opencode-relay}"
CONFIG_DIR="${OPENCODE_CONFIG_DIR:-$HOME/.config/opencode}"
CONFIG_FILE="$CONFIG_DIR/opencode.json"

as_bool() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes|on) printf '1' ;;
    *) printf '0' ;;
  esac
}

NO_CONFIG="$(as_bool "${OPENCODE_RELAY_NO_CONFIG:-0}")"
UPDATE="$(as_bool "${OPENCODE_RELAY_UPDATE:-0}")"

usage() {
  cat <<'EOF'
Usage: install.sh [options]

Options:
  --no-config     install and build only; do not touch opencode.json
  --update        rebuild the existing checkout instead of cloning again
  -h, --help      show this help and exit

Environment:
  OPENCODE_RELAY_REPO       git repository to clone
                            (default: https://github.com/mahyartdb/opencode-relay.git)
  OPENCODE_RELAY_HOME       where the plugin is installed
                            (default: $HOME/.local/share/opencode-relay)
  OPENCODE_CONFIG_DIR       OpenCode config directory
                            (default: $HOME/.config/opencode)
  OPENCODE_RELAY_NO_CONFIG  set to 1 to skip writing the config
  OPENCODE_RELAY_UPDATE     set to 1 to update an existing installation
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-config)
      NO_CONFIG=1
      ;;
    --update)
      UPDATE=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'install.sh: unknown argument: %s\n\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

require() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'install.sh: %s is required but was not found on PATH.\n' "$1" >&2
    exit 1
  fi
}

require bun
printf 'Found bun %s\n' "$(bun --version)"

if [ "$UPDATE" = "1" ]; then
  require git
  if [ ! -e "$INSTALL_DIR/.git" ]; then
    printf 'install.sh: --update needs an existing clone at %s\n' "$INSTALL_DIR" >&2
    printf 'Run this installer without --update to clone it first.\n' >&2
    exit 1
  fi
  printf 'Updating %s ...\n' "$INSTALL_DIR"
  git -C "$INSTALL_DIR" pull --ff-only
elif [ -e "$INSTALL_DIR/.git" ]; then
  printf 'Found an existing clone at %s; rebuilding it.\n' "$INSTALL_DIR"
elif [ -e "$INSTALL_DIR" ]; then
  printf 'install.sh: %s exists but is not a git clone.\n' "$INSTALL_DIR" >&2
  printf 'Remove it or set OPENCODE_RELAY_HOME to another directory.\n' >&2
  exit 1
else
  require git
  mkdir -p "$(dirname "$INSTALL_DIR")"
  printf 'Cloning %s into %s ...\n' "$REPO" "$INSTALL_DIR"
  git clone --depth 1 "$REPO" "$INSTALL_DIR"
fi

printf 'Installing dependencies ...\n'
(cd "$INSTALL_DIR" && bun install --frozen-lockfile)
printf 'Building ...\n'
(cd "$INSTALL_DIR" && bun run build)

PLUGIN="file://$INSTALL_DIR"

print_manual_snippet() {
  cat <<EOF
Add this entry to $CONFIG_FILE:

{
  "plugins": ["$PLUGIN"]
}
EOF
}

if [ "$NO_CONFIG" = "1" ]; then
  echo "Skipping the OpenCode config (--no-config)."
  print_manual_snippet
  echo
  echo 'Done. OpenCode loads the plugin once you add it to the config.'
  exit 0
fi

if [ ! -e "$CONFIG_FILE" ]; then
  mkdir -p "$CONFIG_DIR"
  printf '{"plugins": ["%s"]}\n' "$PLUGIN" >"$CONFIG_FILE"
  printf 'Created %s.\n' "$CONFIG_FILE"
else
  printf 'Updating %s ...\n' "$CONFIG_FILE"
  set +e
  __bun_out="$(CONFIG_FILE="$CONFIG_FILE" PLUGIN="$PLUGIN" bun -e '
const fs = require("node:fs");
const configPath = process.env.CONFIG_FILE;
const plugin = process.env.PLUGIN;

let raw;
try {
  raw = fs.readFileSync(configPath, "utf8");
} catch (error) {
  console.error("install.sh: cannot read " + configPath + ": " + error.message);
  process.exit(6);
}

let config;
try {
  config = JSON.parse(raw);
} catch (error) {
  console.error("install.sh: cannot parse " + configPath + " as JSON: " + error.message);
  process.exit(3);
}

if (config === null || typeof config !== "object" || Array.isArray(config)) {
  console.error("install.sh: " + configPath + " is not a JSON object.");
  process.exit(4);
}

// Two spellings of one Windows path: a trailing slash, or the case of the
// drive letter. Used only for comparison; stored values are kept as written.
const sameEntry = (stored, wanted) => {
  if (typeof stored !== "string") return false;
  if (stored === wanted) return true;
  const trim = (value) => (value.endsWith("/") ? value.slice(0, -1) : value);
  const a = trim(stored);
  const b = trim(wanted);
  if (a === b) return true;
  // A Windows file URL names the same folder whatever the case of the drive
  // letter.
  if (/^file:\/\/\/[a-zA-Z]:\//.test(a) && /^file:\/\/\/[a-zA-Z]:\//.test(b)) {
    return a.toLowerCase() === b.toLowerCase();
  }
  return false;
};

const current = config.plugins === undefined ? [] : config.plugins;
if (!Array.isArray(current)) {
  console.error("install.sh: the \"plugins\" entry in " + configPath + " is not a list.");
  process.exit(5);
}

let appended = false;
if (!current.some((entry) => sameEntry(entry, plugin))) {
  current.push(plugin);
  appended = true;
}
config.plugins = current;

// The deprecated "plugin" key still loads, but "plugins" is the documented
// one. An entry for this plugin that sits under it is moved out, so the plugin
// is not listed twice and does not depend on a deprecated key. Any other entry
// under the deprecated key is left as it is, and so is a value that is neither
// a list nor the one string this installer writes.
let migrated = false;
if (config.plugin !== undefined && (Array.isArray(config.plugin) || typeof config.plugin === "string")) {
  const entries = Array.isArray(config.plugin) ? config.plugin : [config.plugin];
  const kept = entries.filter((entry) => !sameEntry(entry, plugin));
  if (kept.length !== entries.length) {
    if (kept.length === 0) delete config.plugin;
    else config.plugin = kept;
    migrated = true;
  }
}

const stamp = new Date().toISOString().replace(/[:.]/g, "-");
const backup = configPath + ".bak-" + stamp;
fs.copyFileSync(configPath, backup);
fs.writeFileSync(configPath, JSON.stringify(config, null, 2) + "\n");
console.log("Backed up the previous config to " + backup);
if (appended) console.log("APPENDED=1");
if (migrated) console.log("MIGRATED=1");
' 2>&1)"
  status=$?
  set -e
  if [ "$status" -ne 0 ]; then
    # The inline script's own message was captured above; it names the reason
    # and has to reach the user.
    printf '%s\n' "$__bun_out" >&2
    printf 'install.sh: %s was not modified.\n' "$CONFIG_FILE" >&2
    print_manual_snippet >&2
    exit "$status"
  fi
  # The inline script's own messages were captured; the user still gets them.
  printf '%s\n' "$(printf '%s' "$__bun_out" | grep -v -e '^MIGRATED=1$' -e '^APPENDED=1$')"
  if printf '%s' "$__bun_out" | grep -q '^MIGRATED=1$'; then
    printf 'Moved the plugin from the deprecated plugin key to plugins in %s.\n' "$CONFIG_FILE"
  fi
  if printf '%s' "$__bun_out" | grep -q '^APPENDED=1$'; then
    printf 'Added the plugin to %s.\n' "$CONFIG_FILE"
  else
    printf '%s already lists the plugin; rewriting it unchanged.\n' "$CONFIG_FILE"
  fi
fi

echo
echo 'Done. OpenCode loads the plugin from the saved config.'

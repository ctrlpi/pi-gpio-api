#!/bin/bash
# Usage: curl -fsSL https://raw.githubusercontent.com/ctrlpi/pi-gpio-api/main/install.sh | bash
#
# Downloads the release files (no git required) and (re)installs venv dependencies.
# Creates scripts/ with a cpu-temp.sh example. Downloads only when piped into a shell
# or run with --upgrade. Prompts for an API key + agent name on first install (-y for defaults).
# --unlock installs nothing: it only deletes scripts/write.lock, re-enabling /script/write.
set -e

BASE_URL="https://raw.githubusercontent.com/ctrlpi/pi-gpio-api/main"



FILES="main.py lite.py requirements.txt run.sh install.sh LICENSE README.md"
DIR="pi-gpio-api"
SHELLS=(bash sh dash zsh ksh ash)

RUN_AS="$(basename "$0")"
DOWNLOAD=false
for s in "${SHELLS[@]}"; do
  [ "$RUN_AS" = "$s" ] && DOWNLOAD=true
done
ASSUME_YES=false
LITE=false
FULL=false
UNLOCK=false
for arg in "$@"; do
  [ "$arg" = "--upgrade" ] && DOWNLOAD=true
  [ "$arg" = "-y" ] && ASSUME_YES=true
  [ "$arg" = "--lite" ] && LITE=true
  [ "$arg" = "--full" ] && FULL=true
  [ "$arg" = "--unlock" ] && UNLOCK=true
done

# --unlock: only delete scripts/write.lock (/script/write can create it, never remove it), then stop.
if [ "$UNLOCK" = true ]; then
  if [ "$(basename "$PWD")" = "$DIR" ] || { [ -f main.py ] && [ -f install.sh ]; }; then
    DIR="."
  fi
  if [ ! -f "$DIR/main.py" ] && [ ! -f "$DIR/lite.py" ]; then
    echo "Error: no pi-gpio-api install here. Run it from the pi-gpio-api folder or the one holding it." >&2
    exit 1
  fi
  LOCK="$DIR/scripts/write.lock"
  if [ -f "$LOCK" ]; then
    rm "$LOCK"
    echo "Removed $LOCK: script writes are unlocked."
  else
    echo "No $LOCK: script writes were not locked."
  fi
  exit 0
fi

if [ "$DOWNLOAD" = true ] && ! command -v curl >/dev/null 2>&1; then
  echo "Error: curl is required. Install it first (e.g. sudo apt install curl)." >&2
  exit 1
fi

# Ensure Python 3.9+ before downloading.
PYTHON_MIN="3.9"
# Colour only when stderr is a terminal, so a redirected log stays escape-code free.
red() {
  if [ -t 2 ]; then printf '\033[1;31m%s\033[0m\n' "$1" >&2; else printf '%s\n' "$1" >&2; fi
}

# Installs a missing apt package. sudo asks for a password on the terminal; stdin is closed because
# with curl | bash it is this script, which apt-get could swallow.
apt_install() {
  echo "$1 is missing: installing it (sudo may ask for your password)..."
  { sudo apt-get update && sudo apt-get install -y "$1"; } </dev/null
}

if ! command -v python3 >/dev/null 2>&1; then
  red "Error: python3 was not found, and pi-gpio-api needs Python $PYTHON_MIN or newer."
  red "Install it and re-run:"
  red "  sudo apt-get update && sudo apt-get install -y python3 python3-venv"
  exit 1
fi
if ! python3 -c "import sys; raise SystemExit(0 if sys.version_info >= tuple(map(int, '$PYTHON_MIN'.split('.'))) else 1)"; then
  red "Error: Python $(python3 -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])') is too old."
  red "pi-gpio-api needs Python $PYTHON_MIN or newer. Please upgrade, then re-run this installer:"
  red "  sudo apt-get update && sudo apt-get full-upgrade"
  red "On Raspberry Pi OS Buster or older, apt cannot get you there - flash a current"
  red "Raspberry Pi OS image (Bookworm) instead."
  exit 1
fi

# Update in place if already inside the project folder.
if [ "$(basename "$PWD")" = "$DIR" ] || { [ -f main.py ] && [ -f install.sh ]; }; then
  DIR="."
else
  mkdir -p "$DIR"
fi

if [ "$DOWNLOAD" = true ]; then
  for f in $FILES; do
    echo "Downloading $f..."
    curl -fsSL "$BASE_URL/$f" -o "$DIR/$f.tmp"
    mv "$DIR/$f.tmp" "$DIR/$f"   # only replace the old copy once the download completed
  done
  chmod +x "$DIR/run.sh" "$DIR/install.sh"
fi

# Prompt for API key and agent name on first install (use -y for defaults).
CONFIG_FILE="$DIR/config.json"
DEFAULT_KEY="your-secret-key"
DEFAULT_NAME="$(hostname)"
DEFAULT_NAME="${DEFAULT_NAME%.local}"   # macOS hostnames are "Name.local"; no-op elsewhere

ask() {
  local ans=""
  if [ "$ASSUME_YES" = true ]; then
    printf '%s' "$2"
    return
  fi
  # If stdin is not a terminal and we are not in curl-pipe mode, read from stdin
  if [ ! -t 0 ] && [ "$DOWNLOAD" != true ]; then
    read -r ans 2>/dev/null || ans=""
    printf '%s' "${ans:-$2}"
    return
  fi
  # Probe /dev/tty quietly first, so a failure (no controlling terminal, e.g. CI)
  # doesn't also swallow the real read's prompt.
  if { : < /dev/tty; } 2>/dev/null; then
    read -r -p "$1 [$2]: " ans < /dev/tty || ans=""
  elif [ -t 0 ]; then
    read -r -p "$1 [$2]: " ans || ans=""
  fi
  printf '%s' "${ans:-$2}"
}

if [ ! -f "$CONFIG_FILE" ]; then
  echo "No config.json yet - let's set an agent name and API key (Enter to accept the default)."
  AGENT_NAME="$(ask "Agent name" "$DEFAULT_NAME")"
  API_KEY="$(ask "API key" "$DEFAULT_KEY")"
  printf '{\n  "api_key": "%s",\n  "name": "%s"\n}\n' "$API_KEY" "$AGENT_NAME" > "$CONFIG_FILE"
  echo "Saved $CONFIG_FILE - API key '$API_KEY', name '$AGENT_NAME'."
fi

# Prompt for Lite vs Full package if neither --lite nor --full was passed.
if [ "$LITE" != true ] && [ "$FULL" != true ]; then
  echo ""
  echo "pi-gpio-api is available in Lite and Full packages:"
  echo "  - Lite (recommended): lightweight socket server, fast startup, zero"
  echo "    fastapi/pydantic dependencies. Recommended unless you want the interactive"
  echo "    FastAPI /docs pages. Older Raspberry Pi models struggle with the heavy"
  echo "    dependencies and are much better running the lite version."
  echo "  - Full: includes FastAPI, Pydantic, and Uvicorn for interactive /docs pages."
  echo ""
  DEFAULT_CHOICE="Y"
  if [ -x "$DIR/venv/bin/python" ] && "$DIR/venv/bin/python" -c "import fastapi" 2>/dev/null; then
    DEFAULT_CHOICE="n"
  fi
  CHOICE="$(ask "Install the lite version? (Y/n)" "$DEFAULT_CHOICE")"
  case "$CHOICE" in
    [nN]|[nN][oO])
      LITE=false
      ;;
    *)
      LITE=true
      ;;
  esac
fi

# Create scripts folder and seed one example (does not overwrite).
SCRIPTS_DIR="$DIR/scripts"
mkdir -p "$SCRIPTS_DIR"
if [ ! -f "$SCRIPTS_DIR/cpu-temp.sh" ]; then
  cat > "$SCRIPTS_DIR/cpu-temp.sh" <<'SCRIPT'
#!/bin/sh
# CPU temperature in degrees Celsius, as a bare number (e.g. 52.3), not JSON.
# Use it as a sensor: POST /sensor/config/cpu_temp {"script": "cpu-temp.sh"}
awk '{ printf "%.1f\n", $1/1000 }' /sys/class/thermal/thermal_zone0/temp
SCRIPT
  chmod +x "$SCRIPTS_DIR/cpu-temp.sh"
  echo "Created $SCRIPTS_DIR/cpu-temp.sh - configure it with {\"script\": \"cpu-temp.sh\"}"
fi

# Reinstall dependencies into the venv (using --system-site-packages for GPIO).
VENV_DIR="$DIR/venv"
# Recreate the venv if missing or broken.
if [ ! -x "$VENV_DIR/bin/python" ] || ! "$VENV_DIR/bin/python" -c '' 2>/dev/null; then
  # Without python3-venv (which holds ensurepip) the venv would be created with no pip.
  if ! python3 -c 'import ensurepip' 2>/dev/null && ! apt_install python3-venv; then
    red "Error: could not install python3-venv. Install it, then re-run this installer:"
    red "  sudo apt-get update && sudo apt-get install -y python3-venv"
    exit 1
  fi
  [ -d "$VENV_DIR" ] && echo "Rebuilding virtual environment..." || echo "Creating virtual environment..."
  rm -rf "$VENV_DIR"
  python3 -m venv --system-site-packages "$VENV_DIR"
fi
if ! "$VENV_DIR/bin/python" -c '' 2>/dev/null; then
  echo "Error: the virtual environment is not usable (dangling bin/python)." >&2
  echo "Install the venv package and re-run:" >&2
  echo "  sudo apt-get update && sudo apt-get install -y python3-venv" >&2
  echo "  ./install.sh" >&2
  exit 1
fi
if [ "$LITE" = true ]; then
  echo "Installing dependencies (Lite package)..."
  "$VENV_DIR/bin/python" -m pip uninstall -y fastapi pydantic uvicorn >/dev/null 2>&1 || true
else
  echo "Installing dependencies (Full package)..."
fi
# gpiozero is Pi-only; on non-Pi machines main.py uses mock GPIO classes,
# so skip it here without touching requirements.txt.
FILTER_EXPR='^$'
if [ "$LITE" = true ]; then
  FILTER_EXPR='^(fastapi|pydantic|uvicorn)$'
fi
if grep -qi raspberry /proc/device-tree/model 2>/dev/null; then
  # Verify apt-installed GPIO backend (python3-lgpio or python3-rpi.gpio), installing it when missing.
  has_gpio() { python3 -c "import lgpio" 2>/dev/null || python3 -c "import RPi.GPIO" 2>/dev/null; }
  if ! has_gpio; then
    # Bullseye (11) and older have no python3-lgpio.
    OS_VERSION="$(. /etc/os-release 2>/dev/null; echo "${VERSION_ID%%.*}")"
    GPIO_PKG="python3-lgpio"
    [ "${OS_VERSION:-12}" -lt 12 ] 2>/dev/null && GPIO_PKG="python3-rpi.gpio"
    apt_install "$GPIO_PKG" || true
  fi
  if ! has_gpio; then
    echo "Error: a GPIO backend is required. Install one, then re-run this script:" >&2
    echo "  sudo apt-get update && sudo apt-get install -y python3-lgpio     # Bookworm or newer (required on a Pi 5)" >&2
    echo "  sudo apt-get update && sudo apt-get install -y python3-rpi.gpio  # Bullseye or older (no python3-lgpio there)" >&2
    echo "  ./install.sh" >&2
    exit 1
  fi
  if [ "$LITE" = true ]; then
    grep -viE "$FILTER_EXPR" "$DIR/requirements.txt" | "$VENV_DIR/bin/python" -m pip install --quiet -r /dev/stdin
  else
    "$VENV_DIR/bin/python" -m pip install -q -r "$DIR/requirements.txt"
  fi
else
  echo "Not a Raspberry Pi - skipping gpiozero."
  FILTER_EXPR='^gpiozero$'
  if [ "$LITE" = true ]; then
    FILTER_EXPR='^(gpiozero|fastapi|pydantic|uvicorn)$'
  fi
  grep -viE "$FILTER_EXPR" "$DIR/requirements.txt" | "$VENV_DIR/bin/python" -m pip install --quiet -r /dev/stdin
fi

chmod +x "$DIR/run.sh"
echo "Done."

# Print systemd instructions on Raspberry Pi.
if grep -qi raspberry /proc/device-tree/model 2>/dev/null; then
  SERVICE_UNIT="/etc/systemd/system/pi-gpio-api.service"
  if [ -f "$SERVICE_UNIT" ]; then
    # Already a service - new code only takes effect after a restart.
    echo ""
    echo "pi-gpio-api is set up as a systemd service (pi-gpio-api.service)."
    if command -v systemctl >/dev/null 2>&1; then
      echo "  enabled: $(systemctl is-enabled pi-gpio-api 2>/dev/null || echo unknown), active: $(systemctl is-active pi-gpio-api 2>/dev/null || echo unknown)"
    fi
    echo ""
    echo "Please run the following command to restart the service and pick up this install:"
    echo "sudo systemctl restart pi-gpio-api"
  else
    RUN_SH_PATH="$(cd "$DIR" && pwd)/run.sh"
    echo ""
    echo "To start it now and have it start automatically on every boot, copy-paste this:"
    echo ""
    # Rules mark exactly what to copy - the block would run into the surrounding output otherwise.
    echo "------------------------------------------------------------------------"
    cat <<EOF
sudo tee /etc/systemd/system/pi-gpio-api.service > /dev/null <<UNIT
[Unit]
Description=pi-gpio-api GPIO REST server
After=network.target

[Service]
User=$(whoami)
ExecStart=$RUN_SH_PATH
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT
sudo systemctl daemon-reload && sudo systemctl enable --now pi-gpio-api
EOF
    echo "------------------------------------------------------------------------"
  fi
else
  RUN_SH_PATH="$(cd "$DIR" && pwd)/run.sh"
  echo ""
  echo "To start the server, run:"
  echo "  $RUN_SH_PATH"
fi
echo ""
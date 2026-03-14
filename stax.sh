#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════
#  stax — Universal Full-Stack Project CLI
#
#  USAGE:
#    stax init              → scan project, generate stax.yml
#    stax init --force      → regenerate (overwrite)
#    stax setup             → init + install all deps
#    stax run [service]     → start all or one service
#    stax stop              → stop all running services
#    stax status            → show running/stopped status
#    stax build [service]   → build all or one service
#    stax test [service]    → test all or one service
#    stax migrate [service] → run DB migrations
#    stax install [service] → install dependencies
#    stax docker up|down|logs|build|ps
#    stax version           → show version info
#    stax self-install      → install stax globally to /usr/local/bin
#    stax self-uninstall    → remove stax from the system
#    stax help              → show this help
# ═══════════════════════════════════════════════════════════════════

set -uo pipefail

STAX_VERSION="1.0.0"
STAX_INSTALL_DIR="/usr/local/bin"
STAX_INSTALL_PATH="${STAX_INSTALL_DIR}/stax"
STAX_REPO="https://raw.githubusercontent.com/your-org/stax/main/stax.sh"

CONFIG_FILE="stax.yml"
PID_DIR="/tmp/.stax_pids"
mkdir -p "$PID_DIR"

# ── Colors ──────────────────────────────────────────────────────────
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'
RED='\033[0;31m';   BOLD='\033[1m';      RESET='\033[0m'
BLUE='\033[0;34m'

log()     { echo -e "${GREEN}[OK]${RESET} $1"; }
warn()    { echo -e "${YELLOW}[!]${RESET} $1"; }
info()    { echo -e "${CYAN}[>]${RESET} $1"; }
err()     { echo -e "${RED}[X]${RESET} $1"; }
section() { echo -e "\n${BOLD}${BLUE}== $1 ==${RESET}"; }

# ═══════════════════════════════════════════════════════════════════
#  DETECTION ENGINE
#  Returns a pipe-delimited string: fw|run|build|test|migrate|install
#  Empty field means that command is not available for that framework.
# ═══════════════════════════════════════════════════════════════════

detect_framework() {
  local path="$1"

  # ── Django ───────────────────────────────────────────────────────
  if [[ -f "$path/manage.py" ]]; then
    echo "django|python manage.py runserver|python manage.py collectstatic --noinput|python manage.py test|python manage.py migrate|pip install -r requirements.txt"
    return 0
  fi

  # ── requirements.txt sniff ───────────────────────────────────────
  if [[ -f "$path/requirements.txt" ]]; then
    if grep -qsiE "^django" "$path/requirements.txt" 2>/dev/null; then
      echo "django|python manage.py runserver|python manage.py collectstatic --noinput|python manage.py test|python manage.py migrate|pip install -r requirements.txt"
      return 0
    fi
    if grep -qsiE "^fastapi|^uvicorn" "$path/requirements.txt" 2>/dev/null; then
      echo "fastapi|uvicorn main:app --reload||pytest||pip install -r requirements.txt"
      return 0
    fi
    if grep -qsiE "^flask" "$path/requirements.txt" 2>/dev/null; then
      echo "flask|flask run||pytest||pip install -r requirements.txt"
      return 0
    fi
  fi

  # ── pyproject.toml sniff ─────────────────────────────────────────
  if [[ -f "$path/pyproject.toml" ]]; then
    if grep -qsiE "django" "$path/pyproject.toml" 2>/dev/null; then
      echo "django|python manage.py runserver||python manage.py test|python manage.py migrate|pip install -e ."
      return 0
    fi
    if grep -qsiE "fastapi" "$path/pyproject.toml" 2>/dev/null; then
      echo "fastapi|uvicorn main:app --reload||pytest||pip install -e ."
      return 0
    fi
    if grep -qsiE "flask" "$path/pyproject.toml" 2>/dev/null; then
      echo "flask|flask run||pytest||pip install -e ."
      return 0
    fi
  fi

  # ── Generic Python app files ─────────────────────────────────────
  local py_file=""
  [[ -f "$path/app.py" ]]         && py_file="$path/app.py"
  [[ -f "$path/application.py" ]] && py_file="$path/application.py"
  if [[ -n "$py_file" ]]; then
    if grep -qsE "from flask|import flask" "$py_file" 2>/dev/null; then
      echo "flask|flask run||pytest||pip install -r requirements.txt"
      return 0
    fi
  fi
  if [[ -f "$path/main.py" ]]; then
    if grep -qsE "fastapi|uvicorn" "$path/main.py" 2>/dev/null; then
      echo "fastapi|uvicorn main:app --reload||pytest||pip install -r requirements.txt"
      return 0
    fi
    if grep -qsE "from flask|import flask" "$path/main.py" 2>/dev/null; then
      echo "flask|flask run||pytest||pip install -r requirements.txt"
      return 0
    fi
  fi

  # ── PHP / Laravel ────────────────────────────────────────────────
  if [[ -f "$path/artisan" ]]; then
    echo "laravel|php artisan serve||php artisan test|php artisan migrate|composer install"
    return 0
  fi

  # ── Java / Spring (Maven) ────────────────────────────────────────
  if [[ -f "$path/pom.xml" ]]; then
    echo "spring|mvn spring-boot:run|mvn package -DskipTests|mvn test||mvn install"
    return 0
  fi

  # ── Java / Spring (Gradle) ───────────────────────────────────────
  if [[ -f "$path/build.gradle" ]] || [[ -f "$path/build.gradle.kts" ]]; then
    echo "spring-gradle|./gradlew bootRun|./gradlew build|./gradlew test||./gradlew dependencies"
    return 0
  fi

  # ── Flutter ──────────────────────────────────────────────────────
  if [[ -f "$path/pubspec.yaml" ]]; then
    echo "flutter|flutter run|flutter build apk|flutter test||flutter pub get"
    return 0
  fi

  # ── React Native ─────────────────────────────────────────────────
  if [[ -f "$path/metro.config.js" ]] || [[ -f "$path/metro.config.ts" ]]; then
    echo "react-native|npx react-native start|npx react-native run-android|npm test||npm install"
    return 0
  fi

  # ── Tauri ────────────────────────────────────────────────────────
  if [[ -f "$path/src-tauri/tauri.conf.json" ]] || [[ -f "$path/tauri.conf.json" ]]; then
    echo "tauri|cargo tauri dev|cargo tauri build|||npm install"
    return 0
  fi

  # ── Ruby / Rails ─────────────────────────────────────────────────
  if [[ -f "$path/Gemfile" ]]; then
    if grep -qsiE "rails" "$path/Gemfile" 2>/dev/null; then
      echo "rails|rails server||rails test|rails db:migrate|bundle install"
      return 0
    fi
    echo "ruby|ruby app.rb||bundle exec rspec||bundle install"
    return 0
  fi

  # ── Go ───────────────────────────────────────────────────────────
  if [[ -f "$path/go.mod" ]]; then
    echo "go|go run .|go build -o bin/app|go test ./...|||go mod download"
    return 0
  fi

  # ── Rust ─────────────────────────────────────────────────────────
  if [[ -f "$path/Cargo.toml" ]]; then
    echo "rust|cargo run|cargo build --release|cargo test|||cargo build"
    return 0
  fi

  # ── .NET ─────────────────────────────────────────────────────────
  if ls "$path"/*.csproj &>/dev/null 2>&1; then
    echo "dotnet|dotnet run|dotnet build|dotnet test|||dotnet restore"
    return 0
  fi

  # ── Node.js — inspect package.json ───────────────────────────────
  if [[ -f "$path/package.json" ]]; then
    local dep_list=""

    if command -v python3 &>/dev/null; then
      # Reliable JSON parsing
      dep_list=$(python3 - <<PYEOF
import json, sys
try:
    with open("$path/package.json") as f:
        data = json.load(f)
    deps = {**data.get("dependencies", {}), **data.get("devDependencies", {})}
    for k in deps:
        print(k)
except Exception:
    pass
PYEOF
      )
    else
      # Fallback: grep keys from the raw JSON (handles simple formatting)
      dep_list=$(grep -oE '"[a-zA-Z@/][^"]*"\s*:' "$path/package.json" \
                 | sed 's/"//g; s/\s*://' || true)
    fi

    # Check most specific frameworks first
    if echo "$dep_list" | grep -qxF "next";          then echo "nextjs|npm run dev|npm run build|npm test||npm install";                    return 0; fi
    if echo "$dep_list" | grep -qxF "nuxt";          then echo "nuxt|npm run dev|npm run build|npm test||npm install";                      return 0; fi
    if echo "$dep_list" | grep -qF "@angular/core";  then echo "angular|npx ng serve|npx ng build|npx ng test||npm install";               return 0; fi
    if echo "$dep_list" | grep -qxF "electron";      then echo "electron|npm run dev|npm run build|||npm install";                          return 0; fi
    if echo "$dep_list" | grep -qxF "svelte";        then echo "svelte|npm run dev|npm run build|npm test||npm install";                    return 0; fi
    if echo "$dep_list" | grep -qxF "vue";           then echo "vue|npm run dev|npm run build|npm test||npm install";                       return 0; fi
    if echo "$dep_list" | grep -qxF "react"; then
      if echo "$dep_list" | grep -qxF "vite";        then echo "react-vite|npm run dev|npm run build|npm test||npm install";                return 0
      else                                                 echo "react|npm run dev|npm run build|npm test||npm install";                    return 0; fi
    fi
    if echo "$dep_list" | grep -qxF "express";       then echo "express|npm run dev|npm run build|npm test||npm install";                   return 0; fi
    if echo "$dep_list" | grep -qxF "fastify";       then echo "fastify|npm run dev||npm test||npm install";                               return 0; fi

    # Generic Node project
    echo "node|npm start|npm run build|npm test||npm install"
    return 0
  fi

  # Nothing found
  return 1
}

get_category() {
  case "$1" in
    django|flask|fastapi|express|fastify|laravel|spring|spring-gradle|rails|ruby|go|rust|dotnet)
      echo "backend" ;;
    nextjs|nuxt|react|react-vite|vue|angular|svelte)
      echo "frontend" ;;
    flutter|react-native)
      echo "mobile" ;;
    electron|tauri)
      echo "desktop" ;;
    *)
      echo "service" ;;
  esac
}

# Safe field extraction by pipe-delimiter position (1-based)
pf() { echo "$1" | cut -d'|' -f"$2"; }

# ═══════════════════════════════════════════════════════════════════
#  YAML WRITER
# ═══════════════════════════════════════════════════════════════════

write_service_block() {
  local key="$1" fw="$2" path="$3" run_cmd="$4" build_cmd="$5"
  local test_cmd="$6" migrate_cmd="$7" install_cmd="$8" category="$9"
  {
    echo "  ${key}:"
    echo "    type: ${fw}"
    echo "    category: ${category}"
    echo "    path: ${path}"
    [[ -n "$run_cmd"     ]] && echo "    run: \"${run_cmd}\""
    [[ -n "$build_cmd"   ]] && echo "    build: \"${build_cmd}\""
    [[ -n "$test_cmd"    ]] && echo "    test: \"${test_cmd}\""
    [[ -n "$migrate_cmd" ]] && echo "    migrate: \"${migrate_cmd}\""
    [[ -n "$install_cmd" ]] && echo "    install: \"${install_cmd}\""
    echo ""
  } >> "$CONFIG_FILE"
}

# ═══════════════════════════════════════════════════════════════════
#  YAML READER  (pure awk — no yq or python needed at runtime)
# ═══════════════════════════════════════════════════════════════════

get_field() {
  local key="$1" field="$2"
  awk -v key="  ${key}:" -v field="    ${field}:" '
    $0 == key            { in_block=1; next }
    in_block && /^  [^ ]/ { in_block=0 }
    in_block && index($0, field) == 1 {
      sub(/^[^:]+: */, "")
      gsub(/^"|"$/, "")
      print
      exit
    }
  ' "$CONFIG_FILE"
}

list_services() {
  grep -E '^  [a-zA-Z0-9_-]+:$' "$CONFIG_FILE" \
    | sed 's/://; s/^  //'
}

resolve_services() {
  local target="${1:-}"
  if [[ -n "$target" ]]; then
    if ! grep -qE "^  ${target}:$" "$CONFIG_FILE" 2>/dev/null; then
      err "Service '${target}' not found in ${CONFIG_FILE}" >&2
      echo -e "  Available: $(list_services | tr '\n' ' ')" >&2
      exit 1
    fi
    echo "$target"
  else
    list_services
  fi
}

require_config() {
  if [[ ! -f "$CONFIG_FILE" ]]; then
    err "${CONFIG_FILE} not found."
    echo -e "  Run ${BOLD}stax init${RESET} first."
    exit 1
  fi
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: INIT
# ═══════════════════════════════════════════════════════════════════

cmd_init() {
  local force="${1:-}"

  if [[ -f "$CONFIG_FILE" && "$force" != "--force" ]]; then
    warn "${CONFIG_FILE} already exists. Use 'stax init --force' to regenerate."
    exit 0
  fi

  section "Scanning project"
  info "Directory: $(pwd)"

  # Write config header
  cat > "$CONFIG_FILE" <<'YAML'
# stax.yml — generated by stax init
# Edit any command to match your project needs.

services:
YAML

  local found=0

  # ── Root directory ───────────────────────────────────────────────
  local root_result
  root_result=$(detect_framework "." 2>/dev/null) || true
  if [[ -n "$root_result" ]]; then
    local fw cat key
    fw=$(pf "$root_result" 1)
    cat=$(get_category "$fw")
    key="$cat"
    write_service_block \
      "$key" "$fw" "." \
      "$(pf "$root_result" 2)" "$(pf "$root_result" 3)" \
      "$(pf "$root_result" 4)" "$(pf "$root_result" 5)" \
      "$(pf "$root_result" 6)" "$cat"
    log "Detected ${BOLD}${fw}${RESET} at root -> ${CYAN}${key}${RESET}"
    found=$((found + 1))
  fi

  # ── Sub-directories (1 level deep) ───────────────────────────────
  # Load into array to avoid any pipe/subshell/IFS issues in the loop
  local all_dirs=()
  while IFS= read -r d; do
    all_dirs+=("$d")
  done < <(find "." -maxdepth 1 -mindepth 1 -type d | sort)

  for dir in "${all_dirs[@]}"; do
    local name
    name=$(basename "$dir")

    # Skip noise
    case "$name" in
      .git|.github|.vscode|.idea|node_modules|__pycache__|\
      .venv|venv|env|.env|dist|build|target|out|.next|\
      vendor|coverage|.cache|tmp|temp|logs|.terraform)
        continue ;;
    esac

    local result
    result=$(detect_framework "$dir" 2>/dev/null) || true

    if [[ -n "$result" ]]; then
      local fw cat
      fw=$(pf "$result" 1)
      cat=$(get_category "$fw")
      write_service_block \
        "$name" "$fw" "$name" \
        "$(pf "$result" 2)" "$(pf "$result" 3)" \
        "$(pf "$result" 4)" "$(pf "$result" 5)" \
        "$(pf "$result" 6)" "$cat"
      log "Detected ${BOLD}${fw}${RESET} in ${CYAN}${name}/${RESET}"
      found=$((found + 1))
    fi
  done

  # ── Docker Compose ───────────────────────────────────────────────
  if [[ -f "docker-compose.yml" || -f "docker-compose.yaml" || \
        -f "compose.yml"        || -f "compose.yaml" ]]; then
    cat >> "$CONFIG_FILE" <<'YAML'
  docker:
    type: docker
    category: devops
    path: .
    run: "docker compose up"
    up: "docker compose up -d"
    down: "docker compose down"
    logs: "docker compose logs -f"
    build: "docker compose build"
    ps: "docker compose ps"

YAML
    log "Detected ${BOLD}Docker Compose${RESET} -> docker"
    found=$((found + 1))
  fi

  echo ""
  if [[ $found -eq 0 ]]; then
    warn "No frameworks detected. Created empty ${CONFIG_FILE}."
    warn "Add entries manually or run 'stax init --force' after adding your code."
  else
    log "Generated ${BOLD}${CONFIG_FILE}${RESET} with ${BOLD}${found}${RESET} service(s)"
    echo ""
    echo -e "  ${CYAN}Next steps:${RESET}"
    echo -e "   ${BOLD}stax install${RESET}   install all dependencies"
    echo -e "   ${BOLD}stax run${RESET}       start everything"
  fi
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: RUN  — parallel with colored log prefixes
# ═══════════════════════════════════════════════════════════════════

LOG_COLORS=(
  '\033[0;36m' '\033[0;32m' '\033[0;35m'
  '\033[0;33m' '\033[0;34m' '\033[1;36m'
)
COLOR_IDX=0

spawn_service() {
  local key="$1" cmd="$2" cwd="$3"
  local color="${LOG_COLORS[$((COLOR_IDX % ${#LOG_COLORS[@]}))]}"
  COLOR_IDX=$((COLOR_IDX + 1))

  info "Starting ${BOLD}${key}${RESET}  (${cmd})"
  (
    cd "$cwd" 2>/dev/null || { err "Directory not found: $cwd"; exit 1; }
    bash -c "$cmd" 2>&1 | while IFS= read -r line; do
      echo -e "${color}[${key}]${RESET} ${line}"
    done
  ) &
  echo "$!" > "${PID_DIR}/${key}.pid"
}

stop_all_services() {
  echo ""
  warn "Stopping all services..."
  local stopped=0
  for pid_file in "$PID_DIR"/*.pid; do
    [[ -f "$pid_file" ]] || continue
    local pid key
    pid=$(cat "$pid_file")
    key=$(basename "$pid_file" .pid)
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      log "Stopped ${key} (pid ${pid})"
      stopped=$((stopped + 1))
    fi
    rm -f "$pid_file"
  done
  [[ $stopped -eq 0 ]] && info "No running services found."
  exit 0
}

cmd_run() {
  require_config
  local target="${1:-}"
  local svcs=()
  while IFS= read -r s; do svcs+=("$s"); done < <(resolve_services "$target")

  rm -f "$PID_DIR"/*.pid 2>/dev/null || true
  trap stop_all_services SIGINT SIGTERM

  local started=0
  for key in "${svcs[@]}"; do
    local run_cmd path
    run_cmd=$(get_field "$key" "run")
    path=$(get_field "$key" "path")
    [[ -z "$run_cmd" ]] && { warn "${key}: no 'run' command — skipping"; continue; }
    [[ -z "$path"    ]] && path="."
    spawn_service "$key" "$run_cmd" "$path"
    started=$((started + 1))
  done

  [[ $started -eq 0 ]] && { warn "No runnable services found."; exit 0; }
  echo ""
  log "${started} service(s) running — Ctrl+C to stop all"
  wait
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: STOP
# ═══════════════════════════════════════════════════════════════════

cmd_stop() {
  info "Stopping all stax services..."
  local stopped=0
  for pid_file in "$PID_DIR"/*.pid; do
    [[ -f "$pid_file" ]] || continue
    local pid key
    pid=$(cat "$pid_file"); key=$(basename "$pid_file" .pid)
    if kill -0 "$pid" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
      log "Stopped ${key} (pid ${pid})"
      stopped=$((stopped + 1))
    else
      warn "${key}: not running (cleaning stale pid)"
    fi
    rm -f "$pid_file"
  done
  [[ $stopped -eq 0 ]] && info "No running services found."
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: STATUS
# ═══════════════════════════════════════════════════════════════════

cmd_status() {
  require_config
  section "Service status"
  printf "  ${BOLD}%-22s %-16s %-12s %s${RESET}\n" "SERVICE" "TYPE" "CATEGORY" "STATUS"
  echo -e "  ${BLUE}----------------------------------------------------------${RESET}"

  local svcs=()
  while IFS= read -r s; do svcs+=("$s"); done < <(list_services)

  for key in "${svcs[@]}"; do
    local fw cat pid_file status_str
    fw=$(get_field "$key" "type")
    cat=$(get_field "$key" "category")
    pid_file="${PID_DIR}/${key}.pid"

    if [[ -f "$pid_file" ]]; then
      local pid; pid=$(cat "$pid_file")
      if kill -0 "$pid" 2>/dev/null; then
        status_str="${GREEN}running  (pid ${pid})${RESET}"
      else
        status_str="${YELLOW}stopped  (stale)${RESET}"; rm -f "$pid_file"
      fi
    else
      status_str="stopped"
    fi

    printf "  %-22s ${CYAN}%-16s${RESET} %-12s %b\n" \
      "$key" "${fw:-?}" "${cat:-?}" "$status_str"
  done
  echo ""
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: BUILD / TEST / MIGRATE / INSTALL  (shared pattern)
# ═══════════════════════════════════════════════════════════════════

run_for_services() {
  local field="$1" label="$2" target="$3"
  require_config
  local svcs=()
  while IFS= read -r s; do svcs+=("$s"); done < <(resolve_services "$target")
  local ran=0 failed=0
  for key in "${svcs[@]}"; do
    local cmd path
    cmd=$(get_field "$key" "$field")
    path=$(get_field "$key" "path")
    [[ -z "$cmd"  ]] && { warn "${key}: no '${field}' command — skipping"; continue; }
    [[ -z "$path" ]] && path="."
    section "${label}: ${key}"
    if ( cd "$path" && bash -c "$cmd" ); then
      log "${key}: done"
    else
      err "${key}: FAILED"
      failed=$((failed + 1))
    fi
    ran=$((ran + 1))
  done
  [[ $ran    -eq 0 ]] && warn "No services with a '${field}' command found."
  [[ $failed -gt 0 ]] && { err "${failed} service(s) failed"; exit 1; }
}

cmd_build()   { run_for_services "build"   "Build"   "${1:-}"; }
cmd_test()    { run_for_services "test"    "Test"    "${1:-}"; }
cmd_migrate() { run_for_services "migrate" "Migrate" "${1:-}"; }
cmd_install() { run_for_services "install" "Install" "${1:-}"; }

# ═══════════════════════════════════════════════════════════════════
#  CMD: DOCKER
# ═══════════════════════════════════════════════════════════════════

cmd_docker() {
  require_config
  local action="${1:-up}"
  local cmd
  cmd=$(get_field "docker" "$action")

  if [[ -z "$cmd" ]]; then
    # Passthrough fallback
    local dc_arg="$action"
    [[ "$action" == "up"   ]] && dc_arg="up -d"
    [[ "$action" == "logs" ]] && dc_arg="logs -f"
    cmd="docker compose ${dc_arg}"
  fi

  local path
  path=$(get_field "docker" "path")
  [[ -z "$path" ]] && path="."

  section "Docker: ${action}"
  ( cd "$path" && bash -c "$cmd" )
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: SETUP
# ═══════════════════════════════════════════════════════════════════

cmd_setup() {
  cmd_init "${1:-}"
  echo ""
  cmd_install
}

# ═══════════════════════════════════════════════════════════════════
#  HELP
# ═══════════════════════════════════════════════════════════════════

# ═══════════════════════════════════════════════════════════════════
#  CMD: VERSION
# ═══════════════════════════════════════════════════════════════════

cmd_version() {
  echo ""
  echo -e "  ${BOLD}${CYAN}stax${RESET} version ${BOLD}${STAX_VERSION}${RESET}"
  echo ""

  # Show install location
  local install_loc
  install_loc=$(command -v stax 2>/dev/null || echo "(not installed globally)")
  echo -e "  ${BLUE}Location   :${RESET} ${install_loc}"
  echo -e "  ${BLUE}Config file:${RESET} stax.yml"
  echo -e "  ${BLUE}PID dir    :${RESET} ${PID_DIR}"
  echo ""

  # Check for update if curl is available
  if command -v curl &>/dev/null && [[ "$STAX_REPO" != *"your-org"* ]]; then
    info "Checking for updates..."
    local latest
    latest=$(curl -sf "${STAX_REPO%.sh}/VERSION" 2>/dev/null || echo "")
    if [[ -n "$latest" && "$latest" != "$STAX_VERSION" ]]; then
      warn "New version available: ${BOLD}${latest}${RESET}  (you have ${STAX_VERSION})"
      echo -e "  Run ${BOLD}stax self-install${RESET} to upgrade."
    elif [[ -n "$latest" ]]; then
      log "Already up to date (${STAX_VERSION})"
    else
      warn "Could not reach update server — you may be offline."
    fi
  else
    echo -e "  ${YELLOW}Tip:${RESET} Set STAX_REPO in the script to enable update checks."
  fi
  echo ""
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: SELF-INSTALL  — install stax globally
# ═══════════════════════════════════════════════════════════════════

cmd_self_install() {
  local target="${1:-$STAX_INSTALL_PATH}"
  local target_dir
  target_dir=$(dirname "$target")

  section "Installing stax"
  info "Target: ${BOLD}${target}${RESET}"

  # ── Check if already installed ───────────────────────────────────
  if [[ -f "$target" ]]; then
    local installed_ver=""
    installed_ver=$(grep '^STAX_VERSION=' "$target" 2>/dev/null | cut -d'"' -f2 || echo "unknown")
    if [[ "$installed_ver" == "$STAX_VERSION" ]]; then
      warn "stax ${STAX_VERSION} is already installed at ${target}"
      echo -ne "  Reinstall anyway? [y/N] "
      read -r confirm
      [[ "${confirm,,}" != "y" ]] && { info "Aborted."; exit 0; }
    else
      info "Upgrading ${BOLD}${installed_ver}${RESET} → ${BOLD}${STAX_VERSION}${RESET}"
    fi
  fi

  # ── Check write permission ────────────────────────────────────────
  if [[ ! -w "$target_dir" ]]; then
    warn "No write permission to ${target_dir} — trying with sudo..."
    if command -v sudo &>/dev/null; then
      sudo cp "$(realpath "$0")" "$target"
      sudo chmod +x "$target"
    else
      err "sudo not available. Run as root or copy manually:"
      echo -e "  cp $(realpath "$0") ${target} && chmod +x ${target}"
      exit 1
    fi
  else
    cp "$(realpath "$0")" "$target"
    chmod +x "$target"
  fi

  # ── Verify ───────────────────────────────────────────────────────
  if command -v stax &>/dev/null; then
    log "stax ${STAX_VERSION} installed at ${BOLD}${target}${RESET}"
    echo ""
    echo -e "  You can now run ${BOLD}stax${RESET} from anywhere."
    echo -e "  Try: ${CYAN}stax help${RESET}"
  else
    log "Copied to ${target}"
    warn "stax is not in your PATH yet."
    echo ""
    echo -e "  Add this to your shell config (${BOLD}~/.bashrc${RESET} or ${BOLD}~/.zshrc${RESET}):"
    echo -e "    ${CYAN}export PATH=\"${target_dir}:\$PATH\"${RESET}"
    echo -e "  Then run: ${BOLD}source ~/.bashrc${RESET}"
  fi
  echo ""
}

# ═══════════════════════════════════════════════════════════════════
#  CMD: SELF-UNINSTALL  — remove stax from the system
# ═══════════════════════════════════════════════════════════════════

cmd_self_uninstall() {
  section "Uninstalling stax"

  # Find all installed copies
  local locations=()
  local cmd_path
  cmd_path=$(command -v stax 2>/dev/null || true)
  [[ -n "$cmd_path" ]]            && locations+=("$cmd_path")
  [[ -f "$STAX_INSTALL_PATH" ]]   && locations+=("$STAX_INSTALL_PATH")

  # Deduplicate
  local unique_locs=()
  for loc in "${locations[@]}"; do
    local found=0
    for u in "${unique_locs[@]:-}"; do [[ "$u" == "$loc" ]] && found=1 && break; done
    [[ $found -eq 0 ]] && unique_locs+=("$loc")
  done

  if [[ ${#unique_locs[@]} -eq 0 ]]; then
    warn "stax does not appear to be installed globally."
    echo -e "  (Checked: ${STAX_INSTALL_PATH})"
    exit 0
  fi

  echo -e "  ${BOLD}Found stax at:${RESET}"
  for loc in "${unique_locs[@]}"; do
    echo -e "    ${CYAN}${loc}${RESET}"
  done
  echo ""

  # Also mention config/pid cleanup
  local extras=""
  [[ -d "$PID_DIR" ]]  && extras="${extras}\n    ${PID_DIR}  (pid files)"

  echo -e "  ${BOLD}Will also remove:${RESET}"
  [[ -n "$extras" ]] && echo -e "$extras" || echo "    (nothing else)"
  echo ""

  echo -ne "  ${YELLOW}Are you sure you want to uninstall stax? [y/N]${RESET} "
  read -r confirm
  [[ "${confirm,,}" != "y" ]] && { info "Aborted."; exit 0; }
  echo ""

  # Remove binaries
  for loc in "${unique_locs[@]}"; do
    if [[ -w "$(dirname "$loc")" ]]; then
      rm -f "$loc"
      log "Removed ${loc}"
    else
      warn "No write permission — trying sudo for ${loc}..."
      if command -v sudo &>/dev/null; then
        sudo rm -f "$loc" && log "Removed ${loc}"
      else
        err "Could not remove ${loc} — remove manually with: rm ${loc}"
      fi
    fi
  done

  # Remove PID dir
  if [[ -d "$PID_DIR" ]]; then
    rm -rf "$PID_DIR"
    log "Removed ${PID_DIR}"
  fi

  echo ""
  log "stax has been uninstalled."
  echo -e "  ${YELLOW}Note:${RESET} Your ${BOLD}stax.yml${RESET} project files were NOT removed."
  echo ""
}

show_help() {
  echo ""
  echo -e "  ${BOLD}${CYAN}stax${RESET} - Universal Full-Stack Project CLI"
  echo ""
  echo -e "  ${BOLD}SETUP${RESET}"
  echo -e "    ${CYAN}stax init${RESET}               Scan project, detect frameworks, generate stax.yml"
  echo -e "    ${CYAN}stax init --force${RESET}       Regenerate stax.yml (overwrites existing)"
  echo -e "    ${CYAN}stax setup${RESET}              init + install all dependencies in one step"
  echo ""
  echo -e "  ${BOLD}RUNNING${RESET}"
  echo -e "    ${CYAN}stax run${RESET}                Start ALL services in parallel"
  echo -e "    ${CYAN}stax run <service>${RESET}      Start one specific service"
  echo -e "    ${CYAN}stax stop${RESET}               Stop all running services"
  echo -e "    ${CYAN}stax status${RESET}             Show running/stopped status"
  echo ""
  echo -e "  ${BOLD}WORKFLOW${RESET}"
  echo -e "    ${CYAN}stax build   [service]${RESET}  Build one or all"
  echo -e "    ${CYAN}stax test    [service]${RESET}  Run tests for one or all"
  echo -e "    ${CYAN}stax migrate [service]${RESET}  Run DB migrations"
  echo -e "    ${CYAN}stax install [service]${RESET}  Install dependencies"
  echo ""
  echo -e "  ${BOLD}DOCKER${RESET}"
  echo -e "    ${CYAN}stax docker up${RESET}          docker compose up -d"
  echo -e "    ${CYAN}stax docker down${RESET}        docker compose down"
  echo -e "    ${CYAN}stax docker logs${RESET}        docker compose logs -f"
  echo -e "    ${CYAN}stax docker build${RESET}       docker compose build"
  echo -e "    ${CYAN}stax docker ps${RESET}          docker compose ps"
  echo ""
  echo -e "  ${BOLD}SYSTEM${RESET}"
  echo -e "    ${CYAN}stax version${RESET}            Show version and check for updates"
  echo -e "    ${CYAN}stax self-install${RESET}       Install stax globally to /usr/local/bin"
  echo -e "    ${CYAN}stax self-uninstall${RESET}     Remove stax from the system"
  echo ""
  echo -e "  ${BOLD}DETECTED FRAMEWORKS${RESET}"
  echo -e "    Backend  : Django, Flask, FastAPI, Express, Fastify, Laravel, Spring, Rails, Go, Rust, .NET"
  echo -e "    Frontend : React, React+Vite, Next.js, Vue, Nuxt, Angular, Svelte"
  echo -e "    Mobile   : Flutter, React Native"
  echo -e "    Desktop  : Electron, Tauri"
  echo -e "    DevOps   : Docker Compose"
  echo ""
  echo -e "  ${BOLD}EXAMPLE${RESET}"
  echo -e "    ${CYAN}stax init${RESET}               auto-detect everything, write stax.yml"
  echo -e "    ${CYAN}stax setup${RESET}              init + npm install / pip install / etc."
  echo -e "    ${CYAN}stax run${RESET}                start backend + frontend + anything else"
  echo -e "    ${CYAN}stax run backend${RESET}        start only the backend"
  echo -e "    ${CYAN}stax build frontend${RESET}     build only the frontend"
  echo -e "    ${CYAN}stax migrate${RESET}            run all DB migrations"
  echo -e "    ${CYAN}stax docker up${RESET}          spin up compose services"
  echo -e "    ${CYAN}stax test${RESET}               run all test suites"
  echo ""
}

# ═══════════════════════════════════════════════════════════════════
#  INTERACTIVE MENU
# ═══════════════════════════════════════════════════════════════════

show_menu() {
  clear
  echo -e "${BOLD}${CYAN}"
  echo "  +--------------------------------------------+"
  echo "  |       stax  --  Dev Console             |"
  echo "  +--------------------------------------------+"
  echo -e "${RESET}"
  if [[ -f "$CONFIG_FILE" ]]; then
    local svc_list; svc_list=$(list_services | tr '\n' '  ')
    echo -e "  ${BOLD}Services:${RESET} ${CYAN}${svc_list}${RESET}\n"
  else
    echo -e "  ${YELLOW}No stax.yml found -- run option 1 first${RESET}\n"
  fi
  echo -e "  ${BOLD}Setup${RESET}"
  echo "    1) Init (scan + generate stax.yml)"
  echo "    2) Setup (init + install)"
  echo "    3) Install dependencies"
  echo ""
  echo -e "  ${BOLD}Run${RESET}"
  echo "    4) Run all    5) Stop all    6) Status"
  echo ""
  echo -e "  ${BOLD}Workflow${RESET}"
  echo "    7) Build all    8) Test all    9) Migrate all"
  echo ""
  echo -e "  ${BOLD}Docker${RESET}"
  echo "    d1) Up   d2) Down   d3) Logs   d4) Build   d5) PS"
  echo ""
  echo -e "  ${BOLD}System${RESET}"
  echo "    v) Version    i) Self-install    u) Self-uninstall"
  echo ""
  echo "    h) Help    q) Quit"
  echo ""
  echo -ne "${CYAN}  Choose > ${RESET}"
  read -r choice

  case "$choice" in
    1) cmd_init ;;          2) cmd_setup ;;       3) cmd_install ;;
    4) cmd_run ;;           5) cmd_stop ;;        6) cmd_status ;;
    7) cmd_build ;;         8) cmd_test ;;        9) cmd_migrate ;;
    d1) cmd_docker up ;;    d2) cmd_docker down ;; d3) cmd_docker logs ;;
    d4) cmd_docker build ;; d5) cmd_docker ps ;;
    v) cmd_version ;;  i) cmd_self_install ;;  u) cmd_self_uninstall ;;
    h) show_help ;; q|Q) echo "Bye!"; exit 0 ;;
    *) warn "Unknown option."; sleep 1 ;;
  esac

  echo -e "\n${YELLOW}Press Enter to return to menu...${RESET}"
  read -r
  show_menu
}

# ═══════════════════════════════════════════════════════════════════
#  ENTRY POINT
# ═══════════════════════════════════════════════════════════════════

case "${1:-}" in
  init)    cmd_init    "${2:-}" ;;
  setup)   cmd_setup   "${2:-}" ;;
  run)     cmd_run     "${2:-}" ;;
  stop)    cmd_stop ;;
  status)  cmd_status ;;
  build)   cmd_build   "${2:-}" ;;
  test)    cmd_test    "${2:-}" ;;
  migrate) cmd_migrate "${2:-}" ;;
  install) cmd_install "${2:-}" ;;
  docker)  cmd_docker  "${2:-up}" ;;
  version|-v|--version) cmd_version ;;
  self-install)   cmd_self_install "${2:-}" ;;
  self-uninstall) cmd_self_uninstall ;;
  help|-h|--help) show_help ;;
  "") show_menu ;;
  *)
    err "Unknown command: $1"
    echo -e "  Run ${BOLD}stax help${RESET} to see all commands."
    exit 1 ;;
esac
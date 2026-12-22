#!/usr/bin/env bash
# =============================================================================
#  bootstrap.sh  -  first run on a new macOS or Ubuntu (WSL2) machine
# =============================================================================
#
#  Nothing to do first: maxludden/dotfiles is public, so it clones over HTTPS
#  with no SSH key, token or 1Password.
#
#  WHAT IT DOES (6 steps)
#    1. Build tools     macOS: Xcode Command Line Tools | Ubuntu: apt basics
#    2. Homebrew        Homebrew/Linuxbrew, then gum (the UI), chezmoi and gh
#    3. Dotfiles        chezmoi init --apply https://github.com/maxludden/dotfiles.git
#  Then, for secrets, commit signing and pushing (these only warn; setup is done):
#    4. 1Password CLI   install op (macOS/Linux) or find op.exe (WSL); check sign-in
#    5. SSH agent       check the 1Password SSH agent (commit signing, ssh remotes)
#                       and that GitHub accepts its key
#    6. GitHub CLI      sign gh in (token from 1Password, or the browser) so git
#                       can push over HTTPS
#
#  After step 3, chezmoi owns everything else: packages, zsh config, the weekly
#  sync. Re-running this script is safe; finished work is skipped.
#
#  Run ./bootstrap.sh --help for flags.
# =============================================================================
# shellcheck disable=SC2086,SC2119,SC2120  # rule() takes an optional width; $SUDO and $APT_INSTALL are intentionally unquoted
set -euo pipefail

SCRIPT_VERSION="2026.12.22"
DOTFILES_REPO="${DOTFILES_REPO:-https://github.com/maxludden/dotfiles.git}"
# 1Password reference to a GitHub token for `gh` (optional; the browser sign-in is the fallback).
GH_TOKEN_REF="${GH_TOKEN_REF:-op://Dev/Homebrew Personal Access Token/token}"

DRY_RUN=0
PLAIN=0
BRANCH=""

usage() {
  cat <<'USAGE'
Usage: ./bootstrap.sh [options]

First run on a new macOS or Ubuntu (WSL2) machine: gets GitHub access from
1Password, then hands over to chezmoi. Safe to re-run.

Options:
  --dry-run          Show what would happen; change nothing.
  --branch <name>    Apply a branch of the dotfiles repo instead of main (testing).
  --plain            No in-place redraws, spinners or gum (good for logs and CI).
  -h, --help         Show this help.

Environment:
  NO_COLOR=1           Disable colors.
  DOTFILES_REPO=<url>  Repo to apply (default: git@github.com:maxludden/dotfiles.git).
  GH_TOKEN_REF=<ref>   1Password reference to a GitHub token for gh
                       (default: op://Dev/Homebrew Personal Access Token/token).
USAGE
}

parse_args() {
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      --plain)   PLAIN=1 ;;
      --branch)  shift; BRANCH="${1:?--branch needs a name}" ;;
      -h|--help) usage; exit 0 ;;
      *) printf 'Unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
    shift
  done
}


# #############################################################################
#  TERMINAL UI  (same look as setup.sh; gum adds the banner and prompts)
# #############################################################################

setup_ui() {
  FANCY=0   # 1 = redraw progress lines in place (needs a real terminal)
  if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ "$PLAIN" -eq 0 ]; then FANCY=1; fi

  if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ -z "${NO_COLOR:-}" ]; then
    BOLD=$'\033[1m'; DIM=$'\033[2m'; RESET=$'\033[0m'
    RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; BLUE=$'\033[34m'
    MAGENTA=$'\033[35m'; CYAN=$'\033[36m'
  else
    BOLD=""; DIM=""; RESET=""; RED=""; GREEN=""; YELLOW=""; BLUE=""; MAGENTA=""; CYAN=""
  fi

  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*)
      FILL="█"; EMPTY="░"; RULE="─"; S_OK="✓"; S_SKIP="•"; S_FAIL="✗"; S_WARN="!"
      S_ARROW="▸"; S_TODO="→"
      SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏) ;;
    *)
      FILL="#"; EMPTY="-"; RULE="-"; S_OK="+"; S_SKIP="."; S_FAIL="x"; S_WARN="!"
      S_ARROW=">"; S_TODO="->"
      SPIN=('|' '/' '-' $'\\') ;;
  esac
}

# --- run state --------------------------------------------------------------
LOG="${TMPDIR:-/tmp}/bootstrap-$(date +%Y%m%d-%H%M%S)-$$.log"
TOTAL_STEPS=6
STEP=0                 # number of the current step
STEP_TITLE=""
STEP_STARTED=0         # $SECONDS when the current step began
STEP_SKIPPED=""        # reason, when the whole step was skipped
N_OK=0; N_SKIP=0; N_WARN=0; N_FAIL=0      # sub-item counts for the current step
TASK_NAME=""; TASK_TOTAL=1; TASK_DONE=0; TASK_WARNED=0
CHILD=""; KEEPALIVE=""; SOFT=0

# Collected for the final summary (plain indexed arrays: bash 3.2 friendly).
SUMMARY_ROWS=()        # one formatted line per finished step
CHANGES=()             # everything this run created or changed
WARNINGS=()            # soft failures
ACTIONS=()             # things for you to do afterwards

clear_line() { if [ "$FANCY" -eq 1 ]; then printf '\r\033[K'; fi; }

rule() {  # rule [width] -> a horizontal line
  local i out="" width=${1:-64}
  for (( i = 0; i < width; i++ )); do out="$out$RULE"; done
  printf '%s' "$out"
}

bar() {  # bar <current> <total> <width> -> e.g. ████████░░░░
  local cur=$1 total=$2 width=${3:-20} filled i out=""
  if [ "$total" -lt 1 ]; then total=1; fi
  filled=$(( cur * width / total ))
  for (( i = 0; i < width; i++ )); do
    if [ "$i" -lt "$filled" ]; then out="$out$FILL"; else out="$out$EMPTY"; fi
  done
  printf '%s' "$out"
}

fmt_secs() {  # fmt_secs 75 -> 1m15s
  if [ "$1" -ge 60 ]; then printf '%dm%02ds' $(( $1 / 60 )) $(( $1 % 60 )); else printf '%ds' "$1"; fi
}

kv() { printf '  %s%-10s%s %s\n' "$DIM" "$1" "$RESET" "$2"; }          # aligned "key  value"
note() { clear_line; printf '    %s%s%s %s\n' "$CYAN" "i" "$RESET" "$1"; }  # informational line
action() { ACTIONS+=("$1"); }                                          # add to final to-do list

# --- steps ------------------------------------------------------------------

# Close out the current step and store its summary row.
finish_step() {
  [ "$STEP" -gt 0 ] || return 0
  local secs=$(( SECONDS - STEP_STARTED )) sym col result
  if [ -n "$STEP_SKIPPED" ]; then
    sym=$S_SKIP; col=$DIM; result="skipped: $STEP_SKIPPED"
  else
    if [ "$N_FAIL" -gt 0 ]; then sym=$S_FAIL; col=$RED
    elif [ "$N_WARN" -gt 0 ]; then sym=$S_WARN; col=$YELLOW
    else sym=$S_OK; col=$GREEN; fi
    result="$N_OK done, $N_SKIP already ok"
    if [ "$N_WARN" -gt 0 ]; then result="$result, $N_WARN warning(s)"; fi
    if [ "$N_FAIL" -gt 0 ]; then result="$result, $N_FAIL failed"; fi
  fi
  SUMMARY_ROWS+=("$(printf '  %s%s%s %d  %-28s %s%-7s%s %s' "$col" "$sym" "$RESET" \
    "$STEP" "$STEP_TITLE" "$DIM" "$(fmt_secs "$secs")" "$RESET" "$result")")
}

step() {  # step "<title>" "<one-line explanation>"
  finish_step
  local finished=$STEP
  STEP=$(( STEP + 1 )); STEP_TITLE=$1; STEP_STARTED=$SECONDS; STEP_SKIPPED=""
  N_OK=0; N_SKIP=0; N_WARN=0; N_FAIL=0
  printf '\n%s%s%s\n' "$DIM" "$(rule)" "$RESET"
  printf '%sStep %d of %d  %s%s%s%s\n' "$BOLD$BLUE" "$STEP" "$TOTAL_STEPS" "$RESET$BOLD" "$1" "$RESET" ""
  if [ -n "${2:-}" ]; then printf '%s%s%s\n' "$DIM" "$2" "$RESET"; fi
  printf '%sOverall%s [%s%s%s] %d%%  %selapsed %s%s\n\n' "$DIM" "$RESET" "$BLUE" \
    "$(bar "$finished" "$TOTAL_STEPS" 30)" "$RESET" $(( finished * 100 / TOTAL_STEPS )) \
    "$DIM" "$(fmt_secs "$SECONDS")" "$RESET"
}

step_skip() {  # step_skip "<reason>"
  STEP_SKIPPED=$1
  printf '  %s%s Skipped: %s%s\n' "$DIM" "$S_SKIP" "$1" "$RESET"
}

# --- sub-tasks within a step -----------------------------------------------

task_line() {  # task_line [suffix]  -> the live progress line
  local pct=$(( TASK_DONE * 100 / TASK_TOTAL ))
  printf '  %s%s%s %s%s%s [%s%s%s] %d/%d %3d%%  %s' \
    "$CYAN" "$S_ARROW" "$RESET" "$BOLD" "$TASK_NAME" "$RESET" \
    "$GREEN" "$(bar "$TASK_DONE" "$TASK_TOTAL" 20)" "$RESET" \
    "$TASK_DONE" "$TASK_TOTAL" "$pct" "${1:-}"
}

task_start() {  # task_start <name> <number of task_item calls that will follow>
  TASK_NAME=$1; TASK_TOTAL=$2; TASK_DONE=0; TASK_WARNED=0
  if [ "$TASK_TOTAL" -lt 1 ]; then TASK_TOTAL=1; fi
  if [ "$FANCY" -eq 1 ]; then printf '%s' "$(task_line)"
  else printf '  %s %s (%d items)\n' "$S_ARROW" "$TASK_NAME" "$TASK_TOTAL"; fi
}

# Print a finished sub-item as a permanent line, then redraw the live bar under it.
task_item() {  # task_item ok|skip|warn|fail <label>
  local sym col
  TASK_DONE=$(( TASK_DONE + 1 ))
  case "$1" in
    ok)   sym=$S_OK;   col=$GREEN;  N_OK=$(( N_OK + 1 ));     CHANGES+=("$2") ;;
    skip) sym=$S_SKIP; col=$DIM;    N_SKIP=$(( N_SKIP + 1 )) ;;
    warn) sym=$S_WARN; col=$YELLOW; N_WARN=$(( N_WARN + 1 )); WARNINGS+=("$2"); TASK_WARNED=1 ;;
    *)    sym=$S_FAIL; col=$RED;    N_FAIL=$(( N_FAIL + 1 )); TASK_WARNED=1 ;;
  esac
  clear_line
  printf '    %s%s%s %s  %s(%d/%d)%s\n' "$col" "$sym" "$RESET" "$2" "$DIM" "$TASK_DONE" "$TASK_TOTAL" "$RESET"
  if [ "$FANCY" -eq 1 ] && [ "$TASK_DONE" -lt "$TASK_TOTAL" ]; then printf '%s' "$(task_line)"; fi
}

task_end() {
  local sym=$S_OK col=$GREEN
  if [ "$TASK_WARNED" -eq 1 ]; then sym=$S_WARN; col=$YELLOW; fi
  clear_line
  printf '  %s%s%s %s [%s%s%s] %d/%d 100%%\n' "$col" "$sym" "$RESET" "$TASK_NAME" \
    "$col" "$(bar "$TASK_TOTAL" "$TASK_TOTAL" 20)" "$RESET" "$TASK_TOTAL" "$TASK_TOTAL"
}

fail_exit() {
  clear_line
  printf '\n%s%s%s Step %d (%s) failed.%s\n' "$BOLD" "$RED" "$S_FAIL" "$STEP" "$STEP_TITLE" "$RESET" >&2
  printf '%sLast lines of the log (%s):%s\n' "$DIM" "$LOG" "$RESET" >&2
  tail -n 15 "$LOG" | sed 's/^/    /' >&2
  printf '\nFix the problem above and run bootstrap.sh again; finished work is skipped on the next run.\n' >&2
  exit 1
}

# Run a long command with its output captured to $LOG and a spinner + timer on screen.
exec_item() {  # exec_item <label> <command...>
  local label=$1 rc=0 i=0 started=$SECONDS took
  shift
  if [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would run: $label"; return 0; fi
  printf '\n### %s\n' "$label" >>"$LOG"
  if [ "$FANCY" -eq 1 ]; then
    # The live line must fit on one terminal row, or \r can't redraw it and it repeats.
    local cols short=$label max
    cols="$(tput cols 2>/dev/null || echo 80)"
    max=$(( cols - ${#TASK_NAME} - 52 ))
    if [ "$max" -lt 10 ]; then max=10; fi
    if [ "${#short}" -gt "$max" ]; then short="${short:0:$((max - 1))}…"; fi
    "$@" >>"$LOG" 2>&1 </dev/null &
    CHILD=$!
    while kill -0 "$CHILD" 2>/dev/null; do
      printf '\r\033[K%s' "$(task_line "${SPIN[i % ${#SPIN[@]}]} $short $DIM($(fmt_secs $(( SECONDS - started ))))$RESET")"
      i=$(( i + 1 )); sleep 0.1
    done
    wait "$CHILD" || rc=$?
  else
    printf '    … %s\n' "$label"
    "$@" >>"$LOG" 2>&1 </dev/null || rc=$?
  fi
  CHILD=""
  took=$(( SECONDS - started ))
  if [ "$took" -ge 2 ]; then label="$label $DIM($(fmt_secs "$took"))$RESET"; fi
  if [ "$rc" -eq 0 ]; then task_item ok "$label"
  elif [ "$SOFT" -eq 1 ]; then task_item warn "$label failed (continuing; see log)"
  else task_item fail "$label"; fail_exit; fi
  return 0
}
exec_soft() { SOFT=1; exec_item "$@"; SOFT=0; }   # like exec_item, but a failure only warns

cleanup() {
  if [ -n "$CHILD" ]; then kill "$CHILD" 2>/dev/null || true; fi
  if [ -n "$KEEPALIVE" ]; then kill "$KEEPALIVE" 2>/dev/null || true; fi
}


# #############################################################################


# #############################################################################
#  HELPERS
# #############################################################################

have() { command -v "$1" >/dev/null 2>&1; }
can_prompt() { [ -t 0 ] && [ -r /dev/tty ]; }
use_gum() { [ "$FANCY" -eq 1 ] && have gum; }

# confirm "<question>"  -> 0 for yes. gum when available, else a [Y/n] prompt.
confirm() {
  local reply
  clear_line
  if use_gum; then gum confirm "$1" </dev/tty; return $?; fi
  printf '\n    %s%s%s %s[Y/n]%s ' "$BOLD" "$1" "$RESET" "$DIM" "$RESET"
  read -r reply </dev/tty || reply=n
  case "$reply" in [Nn]*) return 1 ;; *) return 0 ;; esac
}

# pause "<what to do>"  -> wait for Enter (used while you flip a 1Password setting).
pause() {
  clear_line
  printf '\n    %s%s%s\n    %sPress Enter when done.%s ' "$BOLD" "$1" "$RESET" "$DIM" "$RESET"
  read -r _ </dev/tty || true
}

# Sets PLATFORM (macos | wsl | linux), OS_NAME, HAVE_APT, SUDO, OP (op or op.exe).
detect_platform() {
  case "$(uname -s)" in
    Darwin)
      PLATFORM=macos
      OS_NAME="macOS $(sw_vers -productVersion 2>/dev/null || echo '?')" ;;
    Linux)
      if grep -qi microsoft /proc/version 2>/dev/null; then PLATFORM=wsl; else PLATFORM=linux; fi
      # shellcheck disable=SC1091
      OS_NAME="$( (. /etc/os-release 2>/dev/null && printf '%s' "${PRETTY_NAME:-Linux}") || echo Linux)"
      if [ "$PLATFORM" = wsl ]; then OS_NAME="$OS_NAME on WSL2"; fi ;;
    MINGW*|MSYS*|CYGWIN*)
      echo "This is Windows' Git Bash. Run bootstrap.sh inside your WSL Ubuntu terminal instead." >&2; exit 1 ;;
    *) echo "Unsupported OS: $(uname -s)" >&2; exit 1 ;;
  esac
  OS_NAME="$OS_NAME ($(uname -m))"
  HAVE_APT=0; if [ "$PLATFORM" != macos ] && have apt-get; then HAVE_APT=1; fi
  SUDO=""; if [ "$PLATFORM" != macos ] && [ "$(id -u)" -ne 0 ]; then SUDO="sudo"; fi
  BREW_NAME="Homebrew"; if [ "$PLATFORM" != macos ]; then BREW_NAME="Linuxbrew"; fi
  OP=op; if [ "$PLATFORM" = wsl ]; then OP=op.exe; fi
  # The 1Password SSH agent's socket on macOS (Linux uses ~/.1password/agent.sock).
  OP_AGENT_SOCK="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
  if [ "$PLATFORM" = linux ]; then OP_AGENT_SOCK="$HOME/.1password/agent.sock"; fi
}

load_brew_env() {
  local b
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew "$HOME/.linuxbrew/bin/brew"; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; return 0; fi
  done
  return 0
}

cache_sudo() {
  [ "$DRY_RUN" -eq 0 ] || return 0
  if [ -z "$SUDO" ] && [ "$PLATFORM" != macos ]; then return 0; fi
  if [ "$PLATFORM" = macos ] && xcode-select -p >/dev/null 2>&1 && have brew; then return 0; fi
  printf '\n%s%s Administrator access is needed for installs.%s %sYou will be asked once.%s\n' \
    "$YELLOW" "$S_WARN" "$RESET" "$DIM" "$RESET"
  sudo -v
  ( while true; do sudo -n true 2>/dev/null; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) >/dev/null 2>&1 &
  KEEPALIVE=$!
}

install_xcode_clt() {
  local marker=/tmp/.com.apple.dt.CommandLineTools.installondemand.in-progress label waited=0
  touch "$marker"
  label="$(softwareupdate -l 2>/dev/null | sed -n 's/^[[:space:]]*\* \(Label: \)\{0,1\}\(Command Line Tools.*\)$/\2/p' | tail -n 1)"
  if [ -n "$label" ]; then sudo softwareupdate -i "$label" --agree-to-license || true; fi
  rm -f "$marker"
  if ! xcode-select -p >/dev/null 2>&1; then
    xcode-select --install >/dev/null 2>&1 || true
    while ! xcode-select -p >/dev/null 2>&1 && [ "$waited" -lt 900 ]; do sleep 5; waited=$(( waited + 5 )); done
  fi
  xcode-select -p >/dev/null 2>&1
}

install_brew() { NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; }

# 1Password CLI from 1Password's apt repo (native Linux only; WSL uses the Windows op.exe).
# https://developer.1password.com/docs/cli/get-started/
install_op_apt() {
  local arch; arch="$(dpkg --print-architecture)"
  curl -fsSL https://downloads.1password.com/linux/keys/1password.asc \
    | $SUDO gpg --dearmor --yes --output /usr/share/keyrings/1password-archive-keyring.gpg
  echo "deb [arch=$arch signed-by=/usr/share/keyrings/1password-archive-keyring.gpg] https://downloads.1password.com/linux/debian/$arch stable main" \
    | $SUDO tee /etc/apt/sources.list.d/1password.list >/dev/null
  $SUDO mkdir -p /etc/debsig/policies/AC2D62742012EA22/ /usr/share/debsig/keyrings/AC2D62742012EA22
  curl -fsSL https://downloads.1password.com/linux/debian/debsig/1password.pol \
    | $SUDO tee /etc/debsig/policies/AC2D62742012EA22/1password.pol >/dev/null
  curl -fsSL https://downloads.1password.com/linux/keys/1password.asc \
    | $SUDO gpg --dearmor --yes --output /usr/share/debsig/keyrings/AC2D62742012EA22/debsig.gpg
  $SUDO apt-get update -y && $SUDO $APT_INSTALL 1password-cli
}

# True when op can talk to a signed-in, unlocked 1Password (app integration).
op_ready() { have "$OP" && "$OP" whoami >/dev/null 2>&1; }

# ssh, as git will run it: Windows ssh.exe on WSL (it reaches the Windows 1Password
# agent), otherwise the normal ssh pointed at the 1Password agent socket.
git_ssh() {
  if [ "$PLATFORM" = wsl ]; then ssh.exe "$@"; else SSH_AUTH_SOCK="$OP_AGENT_SOCK" ssh "$@"; fi
}

# Where that ssh keeps known_hosts.
known_hosts_file() {
  local winhome
  if [ "$PLATFORM" = wsl ]; then
    winhome="$(wslpath "$(cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')")"
    printf '%s/.ssh/known_hosts' "$winhome"
  else
    printf '%s/.ssh/known_hosts' "$HOME"
  fi
}

# Add github.com's host keys, as GitHub publishes them over HTTPS at api.github.com/meta,
# so the first SSH connection is verified instead of trusted blindly.
trust_github_host_keys() {
  local file keys
  file="$(known_hosts_file)"
  keys="$(curl -fsSL https://api.github.com/meta | grep -oE '"(ssh-ed25519|ecdsa-sha2-nistp256|ssh-rsa) [A-Za-z0-9+/=]+"' | tr -d '"')"
  [ -n "$keys" ] || return 1
  mkdir -p "$(dirname "$file")"
  printf '%s\n' "$keys" | sed 's/^/github.com /' >>"$file"
}

github_in_known_hosts() {
  local file; file="$(known_hosts_file)"
  [ -r "$file" ] && grep -q '^github\.com ' "$file"
}

# `ssh -T git@github.com` exits 1 even on success; success is the greeting.
# Keeps what ssh said in SSH_OUT (and the log) so a failure can be explained.
SSH_OUT=""
github_ssh_ok() {
  SSH_OUT="$(git_ssh -T -o BatchMode=yes -o ConnectTimeout=15 git@github.com 2>&1 </dev/null | tr -d '\r')"
  printf '\n### ssh -T git@github.com\n%s\n' "$SSH_OUT" >>"$LOG"
  printf '%s' "$SSH_OUT" | grep -q 'successfully authenticated'
}

# The keys the SSH agent that ssh uses offers (Windows ssh-add.exe on WSL).
agent_keys() {
  if [ "$PLATFORM" = wsl ]; then ssh-add.exe -l 2>&1 </dev/null | tr -d '\r'
  else SSH_AUTH_SOCK="$OP_AGENT_SOCK" ssh-add -l 2>&1 </dev/null; fi
}

# Explain a failed `ssh -T`: print what ssh said and the most likely fix.
explain_ssh_failure() {
  local keys
  keys="$(agent_keys)"
  printf '\n### ssh-add -l\n%s\n' "$keys" >>"$LOG"
  note "ssh said: $(printf '%s' "$SSH_OUT" | tail -n 1)"
  case "$keys" in
    *"Error connecting to agent"*|*"Could not open a connection"*|*"communication with agent failed"*)
      if [ "$PLATFORM" = wsl ]; then
        note "Windows ssh.exe can't reach 1Password's SSH agent. Usually Windows' own"
        note "\"OpenSSH Authentication Agent\" service holds the pipe 1Password needs."
        note "In an administrator PowerShell:  Stop-Service ssh-agent; Set-Service ssh-agent -StartupType Disabled"
        note "Then in 1Password for Windows: Settings > Developer > \"Use the SSH agent\" (turn it off and on)."
      else
        note "ssh can't reach 1Password's SSH agent: Settings > Developer > \"Use the SSH agent\"."
      fi ;;
    *"no identities"*)
      note "1Password's SSH agent is running but offers no keys. Your GitHub key must be an"
      note "\"SSH Key\" item in your Personal (or Private) vault, or allowed in 1Password's agent.toml." ;;
    *)
      case "$SSH_OUT" in
        *"Permission denied (publickey)"*)
          note "1Password offered keys ($(printf '%s\n' "$keys" | grep -c .)), but GitHub accepts none of them for sign-in."
          note "Add the public key at https://github.com/settings/keys as an Authentication key."
          note "(A key added only as a Signing key does not count here.)" ;;
        *"Host key verification failed"*|*"REMOTE HOST IDENTIFICATION"*)
          note "ssh doesn't trust github.com's host key. Check $(known_hosts_file) for an old github.com line." ;;
        *"timed out"*|*"Could not resolve"*|*"Network is unreachable"*)
          note "ssh couldn't reach github.com on port 22 (network, VPN or firewall)." ;;
        *"agent refused"*|*"sign_and_send_pubkey"*)
          note "1Password didn't approve the key. Unlock it and approve the prompt when ssh asks." ;;
      esac ;;
  esac
}

gh_signed_in() { have gh && gh auth status --hostname github.com >/dev/null 2>&1; }


# #############################################################################
#  STEPS
# #############################################################################

APT_OPTS="-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold"
APT_INSTALL="env DEBIAN_FRONTEND=noninteractive apt-get install -y $APT_OPTS"
# build-essential procps file git curl: Linuxbrew prerequisites. gpg: 1Password's apt key.
APT_PKGS=(build-essential procps file git curl ca-certificates gpg zsh)

# Step 1 -----------------------------------------------------------------------
step_build_tools() {
  local pkg
  if [ "$PLATFORM" = macos ]; then
    step "Build tools" "Xcode Command Line Tools: compilers, make and git."
    task_start "Xcode Command Line Tools" 1
    if xcode-select -p >/dev/null 2>&1; then task_item skip "already installed"
    else exec_item "Installing Xcode Command Line Tools (a macOS dialog may appear)" install_xcode_clt; fi
    task_end
  elif [ "$HAVE_APT" -eq 1 ]; then
    step "Build tools" "The apt packages Linuxbrew and 1Password need. (Upgrades come later, from chezmoi.)"
    task_start "apt" $(( ${#APT_PKGS[@]} + 1 ))
    exec_item "apt-get update" $SUDO apt-get update -y
    for pkg in "${APT_PKGS[@]}"; do
      if dpkg -s "$pkg" >/dev/null 2>&1; then task_item skip "$pkg already installed"
      else exec_item "apt install $pkg" $SUDO $APT_INSTALL "$pkg"; fi
    done
    task_end
  else
    step "Build tools" ""
    step_skip "apt-get not found (Ubuntu expected)"
    action "Install with your package manager: ${APT_PKGS[*]}"
  fi
}

# Step 2 -----------------------------------------------------------------------
step_brew() {
  local pkg pkgs=(gum chezmoi gh)
  step "$BREW_NAME" "The package manager, then gum (this UI), chezmoi and the GitHub CLI."
  if [ "$PLATFORM" != macos ] && [ "$(id -u)" -eq 0 ]; then
    step_skip "Linuxbrew can't be installed as root"
    action "Re-run bootstrap.sh as your normal user."
    return 0
  fi
  task_start "$BREW_NAME" $(( ${#pkgs[@]} + 1 ))
  if have brew; then task_item skip "$BREW_NAME already installed"
  else exec_item "Installing $BREW_NAME (a few minutes)" install_brew; load_brew_env; fi
  for pkg in "${pkgs[@]}"; do
    if have brew && brew list --formula "$pkg" >/dev/null 2>&1; then task_item skip "$pkg already installed"
    else exec_item "brew install $pkg" brew install "$pkg"; fi
  done
  task_end
}

# Step 4 -----------------------------------------------------------------------
step_op() {
  local tries=0
  step "1Password CLI" "op reads your secrets; the 1Password app unlocks it (Touch ID on a Mac)."
  task_start "1Password" 2

  if have "$OP"; then task_item skip "$OP already installed"
  elif [ "$PLATFORM" = macos ]; then exec_soft "brew install --cask 1password-cli" brew install --cask 1password-cli
  elif [ "$PLATFORM" = linux ] && [ "$HAVE_APT" -eq 1 ]; then exec_soft "apt install 1password-cli (1Password's repo)" install_op_apt
  else
    task_item warn "op.exe not found from WSL"
    action "On Windows, run: winget install AgileBits.1Password.CLI  (then reopen this terminal and re-run)"
    task_end; return 0
  fi

  if [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would check the 1Password sign-in"; task_end; return 0; fi
  while ! op_ready; do
    tries=$(( tries + 1 ))
    if ! can_prompt || [ "$tries" -gt 3 ]; then
      task_item warn "op can't reach a signed-in 1Password"
      action "In the 1Password app: sign in, then Settings > Developer > Integrate with 1Password CLI."
      task_end; return 0
    fi
    pause "Open the 1Password app, sign in, and turn on Settings > Developer > \"Integrate with 1Password CLI\"."
    "$OP" signin >/dev/null 2>&1 </dev/tty || true
  done
  task_item ok "signed in to 1Password ($("$OP" whoami --format json 2>/dev/null | sed -n 's/.*"email": *"\([^"]*\)".*/\1/p' | head -n 1 | sed 's/@.*/@…/'))"
  task_end
}

# Step 5 -----------------------------------------------------------------------
step_github_ssh() {
  local tries=0
  step "SSH agent" "1Password's SSH agent signs your commits; GitHub should accept its key. Optional."
  task_start "SSH agent" 3

  if [ "$PLATFORM" = wsl ]; then
    if have ssh.exe; then task_item skip "using Windows ssh.exe (reaches the Windows 1Password agent)"
    else task_item warn "ssh.exe not found"; action "Enable OpenSSH Client in Windows Optional Features."; task_end; return 0; fi
  elif [ -S "$OP_AGENT_SOCK" ]; then task_item skip "1Password SSH agent is running"
  elif [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would check the 1Password SSH agent"
  else
    while [ ! -S "$OP_AGENT_SOCK" ] && can_prompt && [ "$tries" -lt 3 ]; do
      tries=$(( tries + 1 ))
      pause "In 1Password: Settings > Developer > turn on \"Use the SSH agent\"."
    done
    if [ -S "$OP_AGENT_SOCK" ]; then task_item ok "1Password SSH agent is running"
    else task_item warn "1Password SSH agent not found"; action "In 1Password: Settings > Developer > Use the SSH agent, then re-run."; task_end; return 0; fi
  fi

  if github_in_known_hosts; then task_item skip "github.com host keys already trusted"
  elif [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would add github.com's published host keys"
  else exec_item "Trust github.com's published host keys (api.github.com/meta)" trust_github_host_keys; fi

  if [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would test ssh -T git@github.com"
  elif github_ssh_ok; then task_item ok "GitHub accepts your 1Password SSH key"
  else
    # Explain, let the user fix it, and try again (up to 3 times) before giving up.
    tries=0
    while :; do
      explain_ssh_failure
      tries=$(( tries + 1 ))
      if [ "$tries" -gt 3 ] || ! can_prompt; then break; fi
      pause "Fix the above, then test again."
      if github_ssh_ok; then break; fi
    done
    if printf '%s' "$SSH_OUT" | grep -q 'successfully authenticated'; then
      task_item ok "GitHub accepts your 1Password SSH key"
    else
      task_item warn "GitHub refused the SSH connection"
      action "Test by hand: $( [ "$PLATFORM" = wsl ] && echo 'ssh.exe' || echo 'ssh' ) -T git@github.com   (keys offered: $( [ "$PLATFORM" = wsl ] && echo 'ssh-add.exe' || echo 'ssh-add' ) -l)"
    fi
  fi
  task_end
}

# Step 6 -----------------------------------------------------------------------
gh_login_with_token() { "$OP" read --no-newline "$GH_TOKEN_REF" | gh auth login --hostname github.com --git-protocol https --with-token; }

step_gh() {
  step "GitHub CLI" "Signs gh in so git can push. Prefers a token stored in 1Password; falls back to the browser."
  task_start "GitHub CLI" 2
  if ! have gh && [ "$DRY_RUN" -eq 0 ]; then task_item warn "gh not installed (brew step skipped?)"
  elif gh_signed_in; then task_item skip "gh already signed in"
  elif [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would sign gh in"
  elif "$OP" read "$GH_TOKEN_REF" >/dev/null 2>&1; then exec_soft "gh auth login with the token from 1Password" gh_login_with_token
  elif can_prompt && confirm "No GitHub token at $GH_TOKEN_REF. Sign gh in with your browser instead?"; then
    if gh auth login --hostname github.com --git-protocol https --web </dev/tty; then task_item ok "gh signed in (browser)"
    else task_item warn "gh sign-in did not finish"; fi
  else
    task_item warn "gh not signed in"
    action "Sign gh in later: gh auth login  (or save a token at $GH_TOKEN_REF and re-run)"
  fi
  if [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would run gh auth setup-git"
  elif gh_signed_in; then exec_soft "Let git push over HTTPS with gh's login (gh auth setup-git)" gh auth setup-git
  else task_item skip "git push sign-in (needs gh signed in)"; fi
  task_end
}

# Step 3 -----------------------------------------------------------------------
chezmoi_init() {
  local args=(init --apply)
  if [ -n "$BRANCH" ]; then args+=(--branch "$BRANCH"); fi
  # Foreground: chezmoi asks its one-time questions (name, email, machine role, ...).
  chezmoi "${args[@]}" "$DOTFILES_REPO" </dev/tty
}

step_dotfiles() {
  step "Dotfiles" "chezmoi clones maxludden/dotfiles over HTTPS, asks a few questions once, then applies it."
  task_start "chezmoi" 1
  if [ "$DRY_RUN" -eq 1 ]; then task_item skip "[dry-run] would run: chezmoi init --apply ${BRANCH:+--branch $BRANCH }$DOTFILES_REPO"
  elif ! have chezmoi; then task_item fail "chezmoi not installed"; fail_exit
  else
    clear_line
    printf '\n'
    if chezmoi_init; then task_item ok "dotfiles applied"
    else task_item fail "chezmoi init --apply failed"; fail_exit; fi
  fi
  task_end
}


# #############################################################################
#  MAIN
# #############################################################################

print_banner() {
  local mode="live (changes will be made)"
  if [ "$DRY_RUN" -eq 1 ]; then mode="${YELLOW}dry run (nothing will be changed)${RESET}"; fi
  if use_gum; then
    gum style --border rounded --border-foreground 212 --foreground 212 --bold --padding "0 2" \
      "Dotfiles bootstrap  v$SCRIPT_VERSION"
  else
    printf '%s%s%s\n' "$MAGENTA" "$(rule)" "$RESET"
    printf '%s  Dotfiles bootstrap%s  %sv%s%s\n' "$BOLD$MAGENTA" "$RESET" "$DIM" "$SCRIPT_VERSION" "$RESET"
    printf '%s%s%s\n' "$MAGENTA" "$(rule)" "$RESET"
  fi
  kv "System" "$OS_NAME"
  kv "User"   "$(id -un)"
  kv "Repo"   "$DOTFILES_REPO${BRANCH:+ (branch $BRANCH)}"
  kv "Mode"   "$mode"
  kv "Log"    "$LOG"
}

print_summary() {
  local line
  finish_step
  printf '\n%s%s%s\n' "$MAGENTA" "$(rule)" "$RESET"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '%s  Dry run finished%s in %s. Nothing was changed.\n' "$BOLD$YELLOW" "$RESET" "$(fmt_secs "$SECONDS")"
  elif [ "${#WARNINGS[@]}" -gt 0 ]; then
    printf '%s  Finished with %d warning(s)%s in %s\n' "$BOLD$YELLOW" "${#WARNINGS[@]}" "$RESET" "$(fmt_secs "$SECONDS")"
  else
    printf '%s  All done%s in %s\n' "$BOLD$GREEN" "$RESET" "$(fmt_secs "$SECONDS")"
  fi
  printf '%s%s%s\n' "$MAGENTA" "$(rule)" "$RESET"
  printf '\n%sSteps%s\n' "$BOLD" "$RESET"
  for line in "${SUMMARY_ROWS[@]}"; do printf '%s\n' "$line"; done
  if [ "${#WARNINGS[@]}" -gt 0 ]; then
    printf '\n%sWarnings%s\n' "$BOLD" "$RESET"
    for line in "${WARNINGS[@]}"; do printf '  %s%s%s %s\n' "$YELLOW" "$S_WARN" "$RESET" "$line"; done
  fi
  printf '\n%sNext%s\n' "$BOLD" "$RESET"
  printf '  %s%s%s Open a new terminal (or run %sexec zsh%s).\n' "$CYAN" "$S_TODO" "$RESET" "$CYAN" "$RESET"
  printf '  %s%s%s From now on: %schezmoi update%s pulls and applies changes.\n' "$CYAN" "$S_TODO" "$RESET" "$CYAN" "$RESET"
  for line in ${ACTIONS[@]+"${ACTIONS[@]}"}; do printf '  %s%s%s %s\n' "$CYAN" "$S_TODO" "$RESET" "$line"; done
  printf '\n%sFull log: %s%s\n' "$DIM" "$LOG" "$RESET"
}

main() {
  parse_args "$@"
  setup_ui
  : > "$LOG"
  trap cleanup EXIT
  trap 'clear_line; printf "\n%sInterrupted during step %d (%s).%s Re-run any time; finished work is skipped.\n" "$YELLOW" "$STEP" "$STEP_TITLE" "$RESET"; exit 130' INT TERM

  detect_platform
  load_brew_env
  print_banner
  cache_sudo

  step_build_tools
  step_brew
  step_dotfiles
  step_op
  step_github_ssh
  step_gh

  print_summary
}

main "$@"

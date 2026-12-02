#!/usr/bin/env bash
# Set up a fresh Mac from this playbook and a private dotfiles repository that
# holds config.yml as a Stow package.
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/inxbit/mac-dev-playbook/master/bootstrap.sh)"
#
# Run it from a terminal, not through `curl | bash`: the Command Line Tools
# dialog, sudo, the GitHub login and the playbook's become prompt all need you.
# Each step is skipped when it is already done, so a rerun is safe. Arguments
# go to ansible-playbook, for example `bootstrap.sh --skip-tags mas` (pass them
# after a placeholder $0 when using `bash -c`: `bash -c "$(curl ...)" - --skip-tags mas`).
set -euo pipefail

PLAYBOOK_REPO=${PLAYBOOK_REPO:-https://github.com/inxbit/mac-dev-playbook.git}
PLAYBOOK_DIR=${PLAYBOOK_DIR:-$HOME/Documents/Projects/mac-dev-playbook}
DOTFILES_REPO=${DOTFILES_REPO:-inxbit/dotfiles}
DOTFILES_DIR=${DOTFILES_DIR:-$HOME/dotfiles}
CONFIG_PACKAGE=${CONFIG_PACKAGE:-mac-dev-playbook}

step() { printf '\n==> %s\n' "$*"; }
die() {
  printf 'bootstrap: %s\n' "$*" >&2
  exit 1
}

[[ $(uname -s) == Darwin ]] || die "this script only runs on macOS."
[[ $(uname -m) == arm64 ]] || die "this script supports Apple Silicon Macs only (Homebrew in /opt/homebrew)."
[[ $EUID -ne 0 ]] || die "run it as your normal user, not with sudo."
[[ -t 0 ]] || die "run it from a terminal with bash -c \"\$(curl ...)\", not curl | bash."

# sudo asks a paired smart card for its PIN before the password, and the
# playbook hands its become password to sudo non-interactively.
if security list-smartcards 2>/dev/null | grep -q ':'; then
  die "unplug your smart card (YubiKey) first, then rerun."
fi

step "Command Line Tools"
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  read -r -p "Finish the Command Line Tools installer, then press Return. "
  xcode-select -p >/dev/null 2>&1 || die "the Command Line Tools are still missing."
fi

step "Rosetta"
if ! /usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null; then
  sudo softwareupdate --install-rosetta --agree-to-license
fi

step "Homebrew"
if [[ ! -x /opt/homebrew/bin/brew ]]; then
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi
eval "$(/opt/homebrew/bin/brew shellenv)"
for formula in ansible gh stow; do
  brew list --formula "$formula" >/dev/null 2>&1 || brew install "$formula"
done

step "GitHub login"
# gh offers to set itself up as git's credential helper. Send that write to a
# throwaway file: a ~/.gitconfig created here would block a dotfiles Stow
# package that links its own ~/.gitconfig. gh repo clone authenticates itself.
if ! gh auth status >/dev/null 2>&1; then
  GIT_CONFIG_GLOBAL=$(mktemp) gh auth login --hostname github.com --git-protocol https --web
fi

# An existing checkout is reused as it is. A folder that exists without .git is
# not ours to fill: iCloud Desktop & Documents can deliver a partial copy of
# ~/Documents before git gets there.
need_clone() {
  [[ ! -d $1/.git ]] || return 1
  [[ ! -e $1 ]] || die "$1 exists but is not a git checkout. Move it away, or let iCloud finish syncing it, then rerun."
}

step "Playbook checkout"
if need_clone "$PLAYBOOK_DIR"; then git clone "$PLAYBOOK_REPO" "$PLAYBOOK_DIR"; fi

step "Dotfiles checkout"
if need_clone "$DOTFILES_DIR"; then gh repo clone "$DOTFILES_REPO" "$DOTFILES_DIR"; fi

# Link only the config package here; the playbook's post-provision tasks link
# the rest. The playbook must be cloned first or its directory is not empty.
step "Playbook config"
if [[ ! -e $PLAYBOOK_DIR/config.yml ]]; then
  stow --no-folding --dir "$DOTFILES_DIR" --target "$HOME" "$CONFIG_PACKAGE"
fi
[[ -e $PLAYBOOK_DIR/config.yml ]] || die "no config.yml in $PLAYBOOK_DIR after stowing $CONFIG_PACKAGE."

step "Ansible requirements"
cd "$PLAYBOOK_DIR"
ansible-galaxy install -r requirements.yml

step "Playbook"
printf 'Sign in to the App Store app first if config.yml lists mas apps, or pass --skip-tags mas.\n'
read -r -p "Press Return to run the playbook. "
ansible-playbook main.yml "$@"

# tmux-setup — make this Ubuntu host pleasant for mosh + tmux work.
#
# Usage:
#   make              # show help
#   make all          # full setup
#   make all SESSION_NAME=work
#
# Idempotent: re-running is safe. Existing ~/.tmux.conf and rc files are
# backed up to ~/.config/tmux-setup-backups/ before any change.

SHELL          := /bin/bash
.ONESHELL:
.SHELLFLAGS    := -euo pipefail -c
.DEFAULT_GOAL  := help

# ----- knobs (override on the command line) -----
SESSION_NAME   ?= oc
TMUX_CONF      := $(HOME)/.tmux.conf
BACKUP_DIR     := $(HOME)/.config/tmux-setup-backups
TS             := $(shell date +%Y%m%d-%H%M%S)
PACKAGES       := tmux mosh openssh-server ncurses-term
RC_FILES       := $(HOME)/.bashrc $(HOME)/.zshrc

.PHONY: help all install-packages tmux-conf shell-rc ssh-setup firewall verify uninstall-rc

# =============================================================================
help:
	@cat <<-'EOF'
		tmux-setup — make this Ubuntu host pleasant for mosh + tmux work.

		Targets:
		  make all              full setup (packages + conf + rc + ssh + firewall + verify)
		  make install-packages apt install tmux, mosh, openssh-server, ncurses-term
		  make tmux-conf        write ~/.tmux.conf (existing file is backed up)
		  make shell-rc         add auto-attach snippet to ~/.bashrc and ~/.zshrc
		  make ssh-setup        enable and start the ssh service
		  make firewall         open ports on ufw (only if ufw is active)
		  make verify           show versions and runtime checks
		  make uninstall-rc     remove the auto-attach snippet from rc files

		Variables (override on the command line):
		  SESSION_NAME=oc       tmux session name to auto-attach to
	EOF

# =============================================================================
all: install-packages tmux-conf shell-rc ssh-setup firewall verify
	@echo
	@echo "✓ Setup complete. Reconnect via mosh; tmux will auto-attach to session '$(SESSION_NAME)'."

# =============================================================================
install-packages:
	@echo "→ Installing: $(PACKAGES)"
	sudo apt-get update -qq
	sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q $(PACKAGES)
	@echo "✓ Packages installed"

# =============================================================================
$(BACKUP_DIR):
	@mkdir -p $@

# -----------------------------------------------------------------------------
tmux-conf: | $(BACKUP_DIR)
	@if [[ -f $(TMUX_CONF) ]]; then
	  cp $(TMUX_CONF) $(BACKUP_DIR)/tmux.conf.$(TS)
	  echo "→ Backed up existing config to $(BACKUP_DIR)/tmux.conf.$(TS)"
	fi
	cat > $(TMUX_CONF) <<'TMUXCONF'
	# ============================================================================
	# Key bindings
	# ============================================================================

	bind -n M-Left  select-pane -L
	bind -n M-Right select-pane -R
	bind -n M-Up    select-pane -U
	bind -n M-Down  select-pane -D

	bind R respawn-pane -k
	bind | split-window -h
	bind - split-window -v
	unbind '"'
	unbind %

	bind r source-file ~/.tmux.conf \; display-message "Config reloaded"

	# ============================================================================
	# General options
	# ============================================================================

	set -g mouse on
	set-option -g allow-rename off

	set  -g default-terminal "tmux-256color"
	set -ag terminal-overrides ",xterm-256color:RGB"
	set -ag terminal-overrides ",xterm*:Tc"

	set -s escape-time 10
	set -g history-limit 50000

	set -g  visual-activity off
	set -g  visual-bell off
	set -g  visual-silence off
	setw -g monitor-activity off
	set -g  bell-action none

	# ============================================================================
	# DESIGN
	# ============================================================================

	set -g pane-border-style        'fg=colour238,bg=colour235'
	set -g pane-active-border-style 'fg=colour51,bg=colour236'

	set -g window-style        'fg=colour247,bg=colour232'
	set -g window-active-style 'fg=colour250,bg=black'

	setw -g mode-style         'fg=colour196,bg=colour238,bold'
	setw -g clock-mode-colour  colour135

	set -g status-position     bottom
	set -g status-justify      left
	set -g status-interval     2
	set -g status-style        'fg=colour137,bg=colour234,dim'
	set -g status-left         ''
	set -g status-left-length  20
	set -g status-right        '#[fg=colour233,bg=colour241,bold] %d/%m #[fg=colour233,bg=colour245,bold] %H:%M:%S '
	set -g status-right-length 50

	setw -g window-status-style          'fg=colour138,bg=colour235,none'
	setw -g window-status-format         ' #I#[fg=colour237]:#[fg=colour250]#W#[fg=colour244]#F '
	setw -g window-status-current-style  'fg=colour81,bg=colour238,bold'
	setw -g window-status-current-format ' #I#[fg=colour250]:#[fg=colour255]#W#[fg=colour50]#F '
	setw -g window-status-bell-style     'fg=colour255,bg=colour1,bold'

	set -g message-style         'fg=colour232,bg=colour166,bold'
	set -g message-command-style 'fg=blue,bg=black'
	TMUXCONF
	echo "→ Wrote $(TMUX_CONF)"
	if pgrep -u $$USER tmux >/dev/null 2>&1; then
	  tmux source-file $(TMUX_CONF) 2>/dev/null && echo "→ Reloaded running tmux" || true
	fi

# =============================================================================
shell-rc: | $(BACKUP_DIR)
	@for rc in $(RC_FILES); do
	  [[ -f $$rc ]] || continue
	  if grep -qF "tmux-auto-attach (managed by tmux-setup Makefile)" "$$rc"; then
	    echo "→ $$rc already has the auto-attach block, skipping"
	    continue
	  fi
	  cp "$$rc" "$(BACKUP_DIR)/$$(basename $$rc).$(TS)"
	  cat >> "$$rc" <<'SNIPPET'

	# >>> tmux-auto-attach (managed by tmux-setup Makefile) >>>
	if [[ $- == *i* && -z "$TMUX" && -n "$SSH_CONNECTION" ]]; then
	  tmux new-session -A -s __SESSION__ -d \; attach -d -t __SESSION__
	fi
	# <<< tmux-auto-attach (managed by tmux-setup Makefile) <<<
	SNIPPET
	  sed -i "s/__SESSION__/$(SESSION_NAME)/g" "$$rc"
	  echo "→ Added auto-attach block to $$rc"
	done

# =============================================================================
ssh-setup:
	@if systemctl list-unit-files ssh.service >/dev/null 2>&1; then
	  sudo systemctl enable --now ssh
	  echo "→ ssh.service enabled and started"
	elif systemctl list-unit-files sshd.service >/dev/null 2>&1; then
	  sudo systemctl enable --now sshd
	  echo "→ sshd.service enabled and started"
	else
	  echo "✗ openssh-server is not installed; run 'make install-packages' first" >&2
	  exit 1
	fi

# =============================================================================
firewall:
	@if ! command -v ufw >/dev/null 2>&1; then
	  echo "→ ufw not installed, skipping firewall rules"
	  exit 0
	fi
	if ! sudo ufw status | grep -q "Status: active"; then
	  echo "→ ufw not active, skipping (enable with: sudo ufw enable)"
	  exit 0
	fi
	sudo ufw allow OpenSSH >/dev/null 2>&1 || sudo ufw allow 22/tcp
	sudo ufw allow 60000:61000/udp comment 'mosh' >/dev/null
	echo "→ Allowed SSH (tcp/22) and mosh (udp/60000:61000) on ufw"

# =============================================================================
verify:
	@set +e
	echo "── Versions ──"
	tmux -V 2>/dev/null            || echo "tmux: NOT INSTALLED"
	ssh -V 2>&1                    || echo "ssh:  NOT INSTALLED"
	{ mosh --version 2>&1 | head -1; } || echo "mosh: NOT INSTALLED"

	echo
	echo "── Terminfo ──"
	if infocmp tmux-256color >/dev/null 2>&1; then
	  echo "tmux-256color: ok"
	else
	  echo "tmux-256color: MISSING (sudo apt install ncurses-term)"
	fi

	echo
	echo "── Services ──"
	if systemctl is-active ssh >/dev/null 2>&1 || systemctl is-active sshd >/dev/null 2>&1; then
	  echo "ssh: active"
	else
	  echo "ssh: inactive"
	fi

	echo
	echo "── Running tmux sessions ──"
	tmux ls 2>/dev/null || echo "(none)"

# =============================================================================
uninstall-rc: | $(BACKUP_DIR)
	@for rc in $(RC_FILES); do
	  [[ -f $$rc ]] || continue
	  if ! grep -qF "tmux-auto-attach (managed by tmux-setup Makefile)" "$$rc"; then
	    continue
	  fi
	  cp "$$rc" "$(BACKUP_DIR)/$$(basename $$rc).$(TS).pre-uninstall"
	  sed -i '/# >>> tmux-auto-attach (managed by tmux-setup Makefile) >>>/,/# <<< tmux-auto-attach (managed by tmux-setup Makefile) <<</d' "$$rc"
	  echo "→ Removed auto-attach block from $$rc"
	done

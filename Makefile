PREFIX ?= $(HOME)/.local
BIN := kigae kigae-session

.PHONY: link install test
link:  ## development: symlink the commands into ~/.local/bin and enable the pre-commit hook
	mkdir -p $(HOME)/.local/bin
	for b in $(BIN); do ln -sfn "$(CURDIR)/bin/$$b" "$(HOME)/.local/bin/$$b"; done
	git config core.hooksPath .githooks

install:  ## copy into $(PREFIX)
	@case '$(PREFIX)' in *[\|\&\"\\\$$\`]*) echo "PREFIX must not contain | & \" \\ \$$ or \`" >&2; exit 1 ;; esac
	install -Dm755 bin/kigae "$(PREFIX)/bin/kigae"
	install -Dm755 bin/kigae-session "$(PREFIX)/bin/kigae-session"
	install -Dm644 -t "$(PREFIX)/lib/kigae" lib/kigae/*.sh
	install -Dm644 share/kigae/switcher/shell.qml "$(PREFIX)/share/kigae/switcher/shell.qml"
	install -Dm755 share/kigae/session/user-session.sh "$(PREFIX)/share/kigae/session/user-session.sh"
	sed -i 's|^S=.*|S="$(PREFIX)/bin/kigae-session"|' "$(PREFIX)/share/kigae/session/user-session.sh"
	install -Dm644 share/kigae/session/kigae-hyprland.desktop "$(PREFIX)/share/kigae/session/kigae-hyprland.desktop"

test:  ## every suite, each in its own sandbox
	for t in tests/*.test.sh; do $$t || exit 1; done

PREFIX ?= $(HOME)/.local
BIN := hyprswap hyprswap-session kigae kigae-session   # kigae*: links under the old name (one release)

.PHONY: link install test
link:  ## development: symlink the commands into ~/.local/bin and enable the pre-commit hook
	mkdir -p $(HOME)/.local/bin
	for b in $(BIN); do ln -sfn "$(CURDIR)/bin/$$b" "$(HOME)/.local/bin/$$b"; done
	git config core.hooksPath .githooks

install:  ## copy into $(PREFIX)
	@case '$(PREFIX)' in *[\|\&\"\\\$$\`]*) echo "PREFIX must not contain | & \" \\ \$$ or \`" >&2; exit 1 ;; esac
	install -Dm755 bin/hyprswap "$(PREFIX)/bin/hyprswap"
	install -Dm755 bin/hyprswap-session "$(PREFIX)/bin/hyprswap-session"
	ln -sfn hyprswap "$(PREFIX)/bin/kigae"
	ln -sfn hyprswap-session "$(PREFIX)/bin/kigae-session"
	install -Dm644 -t "$(PREFIX)/lib/hyprswap" lib/hyprswap/*.sh
	install -Dm644 share/hyprswap/switcher/shell.qml "$(PREFIX)/share/hyprswap/switcher/shell.qml"
	install -Dm755 share/hyprswap/session/user-session.sh "$(PREFIX)/share/hyprswap/session/user-session.sh"
	sed -i 's|^S=.*|S="$(PREFIX)/bin/hyprswap-session"|' "$(PREFIX)/share/hyprswap/session/user-session.sh"
	install -Dm644 share/hyprswap/session/hyprswap-hyprland.desktop "$(PREFIX)/share/hyprswap/session/hyprswap-hyprland.desktop"

test:  ## every suite, each in its own sandbox
	for t in tests/*.test.sh; do $$t || exit 1; done

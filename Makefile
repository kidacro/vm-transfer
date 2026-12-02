# Install and test vm-transfer. There is no build step: the scripts are the program.
PREFIX ?= $(HOME)/.local
BINDIR ?= $(PREFIX)/bin
DESTDIR ?=
CONFIG_HOME ?= $(if $(XDG_CONFIG_HOME),$(XDG_CONFIG_HOME),$(HOME)/.config)
DATA_HOME ?= $(if $(XDG_DATA_HOME),$(XDG_DATA_HOME),$(HOME)/.local/share)
CONFIG_DIR ?= $(CONFIG_HOME)/vm-transfer
CONFIG_FILE ?= $(CONFIG_DIR)/vm-transfer.conf
THUNAR_UCA ?= $(CONFIG_HOME)/Thunar/uca.xml
SERVICEMENUS ?= $(DATA_HOME)/kio/servicemenus

SCRIPTS = vm-transfer vm-transfer-gui vm-transfer-thunar \
          vm-transfer-dolphin vm-transfer-gen-thunar vm-transfer-gen-dolphin

.PHONY: all help test install install-config menus setup uninstall

all:
	@printf 'Nothing to build. Useful targets: make test, make install, make setup\n'

help:
	@printf '%s\n' \
	  'make test           run the regression suite' \
	  'make install        install scripts to $(DESTDIR)$(BINDIR)' \
	  'make install-config copy the example config to $(CONFIG_FILE)' \
	  'make menus          generate Thunar and Dolphin menu entries' \
	  'make setup          install scripts and the config, then stop' \
	  'make uninstall      remove the installed scripts'

test:
	bash tests/run.sh

install:
	install -d "$(DESTDIR)$(BINDIR)"
	install -m 0755 $(SCRIPTS) "$(DESTDIR)$(BINDIR)/"

install-config:
	install -d "$(CONFIG_DIR)"
	@if [ -e "$(CONFIG_FILE)" ]; then \
	  printf 'Keeping existing %s\n' "$(CONFIG_FILE)"; \
	else \
	  install -m 0644 examples/vm-transfer.conf "$(CONFIG_FILE)"; \
	  printf 'Wrote %s\n' "$(CONFIG_FILE)"; \
	fi

# Thunar is skipped when uca.xml does not exist yet; starting Thunar once
# creates it. Dolphin service menus are always written.
menus: install install-config
	@if [ -f "$(THUNAR_UCA)" ]; then \
	  "$(BINDIR)/vm-transfer-gen-thunar" \
	    --config "$(CONFIG_FILE)" \
	    --vm-transfer "$(BINDIR)/vm-transfer" \
	    --thunar "$(BINDIR)/vm-transfer-thunar" \
	    --uca "$(THUNAR_UCA)"; \
	else \
	  printf 'Skipping Thunar menus: %s not found.\n' "$(THUNAR_UCA)"; \
	fi
	"$(BINDIR)/vm-transfer-gen-dolphin" \
	  --config "$(CONFIG_FILE)" \
	  --vm-transfer "$(BINDIR)/vm-transfer" \
	  --dolphin "$(BINDIR)/vm-transfer-dolphin" \
	  --servicemenus "$(SERVICEMENUS)"

setup: install install-config
	@printf '\nNext: edit %s, then run "make menus".\n' "$(CONFIG_FILE)"

uninstall:
	rm -f $(foreach script,$(SCRIPTS),"$(DESTDIR)$(BINDIR)/$(script)")

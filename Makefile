SHELL := /bin/bash

# Per-machine settings, all in one place. Override any of them on the command
# line or from the environment: make brain BRAIN_REMOTE=git@host:me/brain.git
#   LOCAL_ENV     the untracked drop-in every shell sources; BRAIN_DIR and the
#                 other machine-local values are saved there
#   BRAIN_REMOTE  where `make brain` offers to clone the brain from; empty asks
LOCAL_ENV    ?= $(HOME)/.config/bash_aliases.d/99-local.sh
BRAIN_REMOTE ?=
export LOCAL_ENV BRAIN_REMOTE

# Prints one of them, for a script run outside make: make -s print-LOCAL_ENV
print-%:
	@printf '%s\n' '$(subst ','\'',$($*))'

# Dotfiles are stowed from three places, each mirroring $HOME:
#   .           shared/   portable, any machine + any OS
#   devices/    <device>  this hardware, whatever OS is booted
#   os/         <os-id>   OS/desktop userland
#
# Both are detected, so one `make stow` is correct on every install:
#   device from DMI product_version ("ThinkPad T480" -> t480)
#   os     from /etc/os-release, ID first and then ID_LIKE
# A name with no matching directory is skipped rather than failing, so a new
# machine works before its package exists. Override with:
#   make stow DEVICE=x1 OS=arch
#
# macOS has neither of those files, so it goes first: hw.model ("Mac17,8") is
# the only stable id, and it needs a name mapped onto it. Both are `?=`, so a
# DEVICE= on the command line still wins.
# ponytail: one Mac, one sed expression — add a line per machine, not a table.
ifeq ($(shell uname -s),Darwin)
DEVICE ?= $(shell sysctl -n hw.model | sed 's/^Mac17,8$$/macbook-pro-m5-16/')
OS     ?= macos
endif
DEVICE ?= $(shell awk '{print tolower($$NF)}' /sys/class/dmi/id/product_version 2>/dev/null)
# ID, then each word of ID_LIKE, and the first one with a directory in os/ wins:
# a distro built on another reports its own ID and names its base there, so
# Omarchy is ID=omarchy ID_LIKE=arch and belongs to os/arch. Without the second
# half every target that reads $(OS) silently did half its job on this machine —
# `make stow` printed "no package for os 'omarchy' - skipped" and `make apps`
# "no distro apps", one line each, and the Hyprland config was never linked.
# Falling back to nothing but the raw ID when no package matches, so that
# message still names what the machine calls itself rather than its base.
# An OS= on the command line skips this shell entirely (`?=` does not expand a
# variable that is already set), which is what keeps an explicit name explicit:
# a typo stays skipped instead of quietly resolving to the base distro.
OS     ?= $(shell . /etc/os-release 2>/dev/null; \
		for o in $$ID $$ID_LIKE; do [ -d "os/$$o" ] && { echo "$$o"; exit; }; done; echo "$$ID")

DEVICE_PKG := $(shell test -d 'devices/$(DEVICE)' && echo '$(DEVICE)')
OS_PKG     := $(shell test -d 'os/$(OS)' && echo '$(OS)')

STOW_FLAGS := --no-folding -t "$$HOME"

# Bun from PATH, or through mise (mise.toml pins it): make's shell sources no
# rc file, so it has no mise shims on PATH.
# `=`, not `:=`: on CI, qa-deps installs Bun after this file is read.
BUN = $(if $(shell command -v bun),bun,mise x -- bun)

.PHONY: help
help: ## show this help
	@# Two patterns: `##@ Group` opens a section, `## text` after a target
	@# documents it. Both are parsed out of this file, so a target is described
	@# where it is defined and a target with no `##` stays out of the list.
	@# ponytail: escapes inline, no tty check — `make help | less` shows the
	@# codes as text. Gate on `test -t 1` the day anyone pipes this.
	@awk 'BEGIN {FS = ":.*##"; print "usage: make <target>\n"} \
		/^##@/ { printf "\n\033[1m%s:\033[0m\n", substr($$0, 5); next } \
		/^[a-zA-Z0-9_.-]+:.*##/ { printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

##@ Quality assurance
#
# Every target here is read-only: it must not touch the machine it runs on,
# because CI runs the lot on macOS and Ubuntu on every pull request.
#

.PHONY: qa qa-deps pre-push lint format bin-test
qa: qa-deps lint git-config-test apps-test stow-test bin-test claude-settings-test opencode-config-test skills-index-test ## run all checks — this is what CI runs

pre-push: qa ## what bin/git/pre-push.sh runs before a push leaves the machine

qa-deps:
	@# What the checks need, written down next to the checks, so ci.yml is just
	@# `make qa`. No `##`: it is part of qa, not a target to reach for.
	@# A runner is disposable and a laptop is not, so only CI gets to install
	@# anything — anywhere else this says the same thing `make stow` says.
	@# `brew install stow`, not `make apps`: the Brewfile is minutes of packages
	@# CI has no use for, and on Linux there is no brew to begin with.
	@# stow only: zsh is the Mac's system shell and nothing on Linux pulls it in,
	@# `make apps` included — there is no `brew "zsh"` in the Brewfile and there
	@# is no reason to add one. `lint` skips the one file that needs it when it is
	@# missing, and macos.yml is where that file gets parsed.
	@command -v stow >/dev/null && exit 0; \
	if [ -z "$$CI" ]; then echo "qa needs stow - run: make apps"; exit 1; \
	elif command -v brew >/dev/null; then brew install stow; \
	else sudo apt-get update && sudo apt-get install -y stow; fi
	@# yq, for the same reason: bin/rss/add.test.sh skips itself without one,
	@# and a check that silently runs nothing is worse than no check. A laptop
	@# needs neither branch — mise.toml pins the version and the scripts reach
	@# it with `mise x`, so having mise is enough. Both runners carry brew, so
	@# that is the branch CI actually takes; the apt line is for a Linux box
	@# with neither, and is deliberately not how the pinned version is got.
	@if command -v yq >/dev/null || command -v mise >/dev/null; then exit 0; fi; \
	if [ -z "$$CI" ]; then echo "qa needs yq - run: make apps, then mise install"; exit 1; \
	elif command -v brew >/dev/null; then brew install yq; \
	else sudo apt-get update && sudo apt-get install -y yq; fi
	@# Bun, for the *.test.ts bin-test runs and the *.ts lint parses. CI gets it
	@# from mise-action in ci.yml, at the version mise.toml pins.
	@command -v bun >/dev/null || command -v mise >/dev/null || \
		{ echo "qa needs bun - run: make apps, then mise install"; exit 1; }

lint: ## parse every shell file without running it, type-check and format-check the Bun scripts
	@# -n is parse-only, so nothing here is sourced or executed. A typo in a
	@# stowed rc file otherwise surfaces as a broken login shell on the next
	@# machine, which is a bad place to find out.
	@for f in $$(git ls-files '*.sh' '.bashrc' 'devices/*/system/etc/grub.d/*'); do echo "== $$f"; bash -n "$$f" || exit 1; done
	@# Python gets the same treatment, for the same reason: ast.parse rather than
	@# py_compile, which is also parse-only but leaves a __pycache__ behind in a
	@# tree that has no reason to hold one.
	@for f in $$(git ls-files '*.py'); do echo "== $$f"; \
		python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read(), sys.argv[1])' "$$f" || exit 1; done
	@# TypeScript gets a full type check, not just a parse: running a .ts, Bun
	@# checks no types, `bun check` does (Bun 1.4.3+). The Bun types are
	@# bin/package.json's one dev dependency, from the lockfile, scripts off.
	@echo "== bin/**/*.ts (bun check)"; if command -v bun >/dev/null || command -v mise >/dev/null; then \
		cd bin && $(BUN) install --frozen-lockfile --ignore-scripts >/dev/null && $(BUN) check --no-pretty; \
	else echo "   SKIPPED (no bun)"; fi
	@# Formatted as `make format` leaves it: oxfmt, pinned in bin/package.json,
	@# set in bin/.oxfmtrc.json. Long lines are wrapped by it; the naming and
	@# the one-step-per-line it cannot see are in AGENTS.md.
	@echo "== bin/**/*.ts (oxfmt --check)"; if command -v bun >/dev/null || command -v mise >/dev/null; then \
		cd bin && $(BUN) x oxfmt --check '**/*.ts'; \
	else echo "   SKIPPED (no bun)"; fi
	@# The zsh file gets the zsh parser: bash accepts most of it and would miss
	@# the rest (fpath arrays, autoload).
	@# Skipped where there is no zsh, which is every Linux box here — the file is
	@# macOS-only by nature, and `make lint` that cannot be run on the machine in
	@# front of me is a check I stop running. It is not thereby unchecked: CI's
	@# macos.yml runs this too and zsh is the system shell there, so a syntax
	@# error in it still turns a pull request red.
	@if command -v zsh >/dev/null; then echo "== os/macos/.zshrc"; zsh -n os/macos/.zshrc; \
	else echo "== os/macos/.zshrc  SKIPPED (no zsh here - CI's macOS job parses it)"; fi
	@# PowerShell the same way, with its own parser and skipped the same way:
	@# Windows never runs make, but both CI runners ship pwsh, so a broken
	@# os/windows/apply.ps1 still turns a pull request red.
	@if command -v pwsh >/dev/null; then for f in $$(git ls-files '*.ps1'); do echo "== $$f"; F="$$f" pwsh -NoProfile -Command '$$e = $$null; [void][System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $$env:F), [ref]$$null, [ref]$$e); if ($$e) { $$e | ForEach-Object { "$$_" }; exit 1 }' || exit 1; done; \
	else echo "== *.ps1  SKIPPED (no pwsh here - CI parses them)"; fi

format: ## format the Bun scripts under bin/ with oxfmt, as make lint checks them
	@cd bin && $(BUN) install --frozen-lockfile --ignore-scripts >/dev/null && $(BUN) x oxfmt '**/*.ts'

bin-test: ## run every *.test.sh and *.test.ts — self-contained, no machine state touched
	@# Found by git, not by a glob per directory: a test one level deeper, or in a
	@# folder nobody added here, still runs. Run by path, so the shebang picks the
	@# shell. `rc`, because a for loop exits with the status of its *last*
	@# iteration: without it a failure in any but the last test is reported green,
	@# and this is what CI gates on. It also reports every failure in one run, and
	@# names it: the error arrives after the last test, whichever that was.
	@# The loop is the one in shared/.agents/rules/shell-scripts.md; change both.
	@rc=0; for t in $$(git ls-files '*.test.sh'); do \
		echo "== $$t"; "./$$t" || { echo "FAIL $$t"; rc=1; }; \
	done; \
	for t in $$(git ls-files '*.test.ts'); do \
		echo "== $$t"; $(BUN) test "./$$t" || { echo "FAIL $$t"; rc=1; }; \
	done; exit $$rc

.PHONY: claude-settings-test
claude-settings-test: ## check the stowed Claude settings parse and stay machine-independent
	@# It is one file for every machine, so a path that only exists on one is a
	@# bug the other machine finds silently — the setting is simply ignored
	@# there. $$HOME instead, and anything genuinely local (a client checkout, a
	@# per-machine socket) goes in ~/.claude/settings.local.json, which is not
	@# tracked. That file is also why this repo being public is survivable.
	@python3 -c 'import json;json.load(open("shared/.claude/settings.json"))'
	@grep -nE '"[^"]*/(Users|home)/' shared/.claude/settings.json \
		&& { echo "^ only true on one machine - use \$$HOME, or move it to ~/.claude/settings.local.json"; exit 1; } \
		|| true
	@# The path check is necessary but not sufficient. Auto mode writes an
	@# autoMode block describing the checkout it was onboarded in — org, repo,
	@# remote, deploy targets, sensitive files — and only some of those lines
	@# spell a path, so grepping the strings inside it would miss the rest.
	@# It is per-machine and per-project state by definition, so reject the
	@# key itself and let ~/.claude/settings.local.json hold it.
	@grep -n '"autoMode"' shared/.claude/settings.json \
		&& { echo "^ per-project onboarding state, and it names the checkout - move it to ~/.claude/settings.local.json"; exit 1; } \
		|| true

.PHONY: skills-index-test
skills-index-test: ## check every skill has a row in the skills index
	@# The folders stay flat for the loaders, so the index is the only grouping;
	@# a skill added without a row there is one nobody finds by browsing.
	@rc=0; for s in shared/.agents/skills/*/SKILL.md; do n=$${s%/SKILL.md}; n=$${n##*/}; \
		grep -qF "]($$n/SKILL.md)" shared/.agents/skills/README.md || { echo "no row for $$n in shared/.agents/skills/README.md"; rc=1; }; \
	done; exit $$rc

.PHONY: opencode-config-test
opencode-config-test: ## check the stowed opencode config parses and stays machine-independent
	@# The same contract as the Claude settings: one file for every machine, so
	@# a path that only exists on one is a bug the other machine finds silently.
	@# The rules glob is the one path worth checking here — a literal /Users or
	@# /home would load nothing on the other machines. ~/ is expanded by opencode
	@# itself (the source resolves "~/x" against $HOME before globbing).
	@python3 -c 'import json;json.load(open("shared/.config/opencode/opencode.json"))'
	@python3 -c 'import json;json.load(open("shared/.config/opencode/cli.json"))'
	@grep -nE '"[^"]*/(Users|home)/' shared/.config/opencode/opencode.json \
		&& { echo "^ only true on one machine - use \$$HOME (via ~), or opencode ignores it"; exit 1; } \
		|| true
	@# The one exception is the pencil MCP binary: Pen is macOS-only, so its
	@# path cannot be portable in principle. Sanity-check it is the only one.
	@# (Counted against the mcp block, so a future machine-specific path in the
	@# middle of the file fails while this one still passes.)
	@test "$$(grep -cE '"/[^"]*"' shared/.config/opencode/opencode.json)" -le 3 \
		|| { echo "^ expected only /Applications/Pen.app in the mcp section"; exit 1; }
	@# opencode resolves bash permissions by last matching rule, not by most
	@# specific, so key order in the file is the rule. "*": "ask" first or it
	@# buries everything; every deny after every allow or "gh *" re-permits
	@# "gh pr merge". JSON key order is invisible in review, hence the check.
	@python3 -c 'import json,collections,sys;\
		b=json.load(open("shared/.config/opencode/opencode.json"),object_pairs_hook=collections.OrderedDict)["permission"]["bash"];\
		v=list(b.values());\
		sys.exit("catch-all must be the first key" if list(b)[0]!="*" else\
		"every deny must come after every allow" if "allow" in v[v.index("deny"):] else 0)'

##@ Security
#
# Separate from qa because it is the same answer on every OS, so CI runs it once
# instead of once per matrix leg, and because it needs Docker, which qa
# deliberately does not.
#

# The scanners run from images mirrored into my GHCR, ghcr.io/landsman/<tool>-mirror,
# one per bin/<tool>/Dockerfile. Pinned: an unpinned scanner turns someone else's
# release into a red build on an unrelated PR, or worse — trivy's own GitHub
# Action had its tags hijacked in March 2026. Each version lives on one FROM line,
# by tag and digest, the one syntax Dependabot bumps on its own; bin/mirror/image.sh
# reads it back rather than keeping a second copy.
#
# One mirror for every repo of mine that scans, rather than one per repo. Docker
# Hub rate-limits anonymous pulls and CI runners share IPs, so the upstream pull
# is the part of this that breaks on someone else's bad afternoon.
#
# It is user-scoped (ghcr.io/landsman/...) and public, which is what makes it
# shared: any repo pulls it with no login, and no repo needs write access to it.
# Pushing is the half that does not generalise — a repo's GITHUB_TOKEN can only
# write to packages under its own owner — so one repo publishes and the rest
# consume. This is that repo: .github/workflows/mirror.yml, which runs when a
# FROM line changes on main.
MIRRORED = semgrep trivy
SEMGREP_SKIP = yaml.github-actions.security.github-actions-mutable-action-tag.github-actions-mutable-action-tag

.PHONY: security audit mirror
security: ## scan for leaked secrets and unsafe workflow config (needs Docker)
	@# Docker rather than an install, because semgrep is a python toolchain and
	@# this repo installs nothing on a laptop it is not asked to. The same script
	@# the shared semgrep workflow runs, so a laptop and CI agree; it falls back
	@# to the upstream image, by digest, until a bump is mirrored.
	@docker info >/dev/null 2>&1 || { echo "semgrep skipped (docker not running)"; exit 0; }; \
	BASE_PACKS="p/secrets p/ci" BASE_EXCLUDE_RULES=$(SEMGREP_SKIP) SCAN_PATH=. \
		bin/semgrep/scan.sh scan bin/semgrep/Dockerfile
	@# That one rule wants every action pinned to a 40-character SHA. Actions are
	@# referenced by major tag here instead — see AGENTS.md — so the rule would
	@# fail every run for a deliberate decision, and a check that is red on
	@# purpose is a check nobody reads. Excluded by id rather than by dropping
	@# p/ci, which still has plenty to say about workflow config.
	@# Two packs, both of which have something to say about a dotfiles repo:
	@# p/secrets is the real risk here — a token pasted into .gitconfig or an rc
	@# file is public the moment it is pushed. p/ci reads .github/workflows.
	@# There is no bash or shell pack in the registry (p/bash and p/shell both
	@# 404), so `make lint` remains what checks the scripts themselves.

audit: ## known vulnerabilities in what is installed on this machine (Homebrew today)
	@# What a laptop runs, not what a repo pins — the lockfiles are CI's job
	@# (.github/workflows/dependencies.yml). bin/audit/check.sh says which
	@# sources it checked and which it skipped; HIGH and up unless SEVERITY=.
	@# It fails closed: an answer it cannot read, or no source to check, fails.
	@bin/audit/check.sh

mirror: ## copy every scanner version into my GHCR (CI does this on a bump)
	@# Normally reached by the mirror workflow, which runs itself when a FROM
	@# line changes on main and logs in with the repo's own CI token. Runnable
	@# here too, after a `docker login ghcr.io` with a PAT that has
	@# write:packages. To mirror a different version, edit the FROM line — there
	@# is no override, because a version passed on the command line is a version
	@# no file records. Every tool, every time: republishing an unchanged one
	@# is harmless, and deciding which one changed is logic with nothing to gain.
	@# A first push creates the package *private*; make it public once, in the
	@# package settings, or the other repos cannot pull it anonymously.
	@for t in $(MIRRORED); do bin/mirror/image.sh publish "$$t" || exit 1; done

##@ Apps and packages
#
# The Brewfile on every machine, plus whatever the distro has to supply itself.
# Called `apps` rather than `brew` because Homebrew is only most of it: the GUI
# half on Linux comes from vendor apt repos.
#

.PHONY: apps apps-test
apps: ## install Homebrew if missing, then the Brewfile, then the distro's own apps, then audit them
	@command -v brew >/dev/null \
		|| /bin/bash -c "$$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
	@# A just-installed brew is not on PATH in *this* shell yet — the installer
	@# only adds it to the shell rc — so look where the two ports put it.
	@# `--no-upgrade`: this target's job is to make the machine match the
	@# Brewfile, not to be update day. Without it every run re-downloads the
	@# casks that update themselves — brew still has them at the old version —
	@# and adding one line costs half an hour. Upgrading is `brew upgrade`.
	@# `--verbose`, because without it this step is silent for as long as it
	@# runs. `brew bundle` prints one "Installing <name>" line per entry, hands
	@# the whole list to a single `brew install` — upstream's own doing, its
	@# `--jobs` is deprecated with "installations use package managers' native
	@# batching" — and then buffers that command's output to print only if it
	@# fails. On a fresh Linux box that is twenty quiet minutes, because every
	@# poured bottle is relocated with patchelf there, and silence that long is
	@# indistinguishable from a hang. Verbose passes brew's own output straight
	@# through, so every "==> Pouring" is a sign of life; the cost is a
	@# "Skipping install" line per entry on a machine already in line.
	@# The elapsed line is the other half: it says how long this took on this
	@# machine instead of leaving the next run to guess. It prints whether the
	@# install worked or not, which is what the saved status is for.
	@b=$$(command -v brew \
		|| ls /opt/homebrew/bin/brew /home/linuxbrew/.linuxbrew/bin/brew 2>/dev/null | head -1); \
		start=$$(date +%s); \
		"$$b" bundle --no-upgrade --verbose --file Brewfile; status=$$?; \
		elapsed=$$(( $$(date +%s) - start )); \
		echo "make apps: the Brewfile took $$((elapsed / 60))m$$((elapsed % 60))s"; \
		exit $$status
	@# Yarn, which is here rather than in the Brewfile because corepack cannot
	@# be. Node bundled corepack until 25 and dropped it, and every way of
	@# installing it since ships pnpm and pnpx shims of its own: `brew install
	@# corepack` wants to unlink the Brewfile's pnpm, and `npm i -g corepack`
	@# refuses to overwrite its symlink. Its own prefix parks those two shims
	@# where nothing looks for them, and `enable yarn` links only the wanted
	@# pair into ~/.local/bin — on PATH from os/macos/.zshrc and .bashrc. No
	@# version here on purpose: corepack reads each project's packageManager
	@# field, so a repo pinned to yarn@4.7.0 gets 4.7.0 and this stays still.
	@# The PATH line is the same fresh-machine problem as above — a brew that
	@# installed node a second ago is not on this shell's PATH, and npm, node
	@# and corepack's own `env node` shebang all need it.
	@command -v yarn >/dev/null || { \
		b=$$(command -v brew \
			|| ls /opt/homebrew/bin/brew /home/linuxbrew/.linuxbrew/bin/brew 2>/dev/null | head -1); \
		PATH="$$(dirname "$$b")":"$$PATH"; \
		mkdir -p "$$HOME/.local/bin"; \
		npm i -g --prefix "$$HOME/.local/opt/corepack" corepack; \
		"$$HOME/.local/opt/corepack/bin/corepack" enable yarn --install-directory "$$HOME/.local/bin"; \
		ln -sf "$$HOME/.local/opt/corepack/bin/corepack" "$$HOME/.local/bin/corepack"; }
	@# The GUI half of the Brewfile is `if OS.mac?`, because a cask installs on
	@# Linux only when it ships a Linux build and almost no GUI app does. What
	@# the distro has to supply instead lives next to that OS's dotfiles, using
	@# the same $(OS) detection `make stow` uses. No file, nothing to do — which
	@# is how macOS skips this without a guard.
	@if [ -f 'os/$(OS)/install-apps.sh' ]; then bash 'os/$(OS)/install-apps.sh'; \
		else echo "no distro apps for os '$(OS)' - skipped"; fi
	@# Last, what the machine now has installed, checked for known
	@# vulnerabilities — so the audit happens every time a machine is set up
	@# or brought back in line, not only when someone remembers it. Reported,
	@# not a reason to stop: this target installs, and `make apps stow` on a new
	@# machine should not halt at a CVE. `make audit` on its own is strict. The
	@# PATH line is the fresh-machine problem again: brew may not be on it yet.
	@b=$$(command -v brew \
		|| ls /opt/homebrew/bin/brew /home/linuxbrew/.linuxbrew/bin/brew 2>/dev/null | head -1); \
		PATH="$$(dirname "$${b:-/nonexistent/brew}")":"$$PATH" $(MAKE) --no-print-directory audit \
		|| echo "make apps: the audit above found something or could not look — 'brew upgrade', then 'make audit'"

apps-test: ## parse the Brewfile without installing anything
	@# The Brewfile is Ruby, and `make apps` is the first thing a new machine
	@# runs — a syntax error there is found with no shell and no editor. `list`
	@# parses it and prints; it installs nothing and talks to no network.
	@command -v brew >/dev/null || { echo "brew not installed - skipped"; exit 0; }; \
		HOMEBREW_NO_AUTO_UPDATE=1 brew bundle list --file Brewfile >/dev/null

##@ Local models and docs
#
# ollama itself is a Brewfile line like anything else. The models are not: they
# are tens of gigabytes each, and a fresh machine should not spend an hour on
# them inside `make apps`. Hence a target of its own, run when wanted.
#
# The upstream docs the agent rules grep are here for the same reason: external
# content, wanted on a machine that writes workflows and pointless on one that
# does not. Both clones live under ~/projects with everything else.
#

# What this machine keeps locally. `ollama launch <agent>` offers the models
# that are actually pulled, so a model missing here is a model missing from that
# menu. Add a line, run `make ollama`.
OLLAMA_MODELS := qwen3-coder:30b

.PHONY: ollama
ollama: ## pull the local models (tens of GB - deliberately not part of make apps)
	@command -v ollama >/dev/null || { echo "ollama not installed - run: make apps"; exit 1; }
	@# The formula ships a server that nothing starts on its own - the cask this
	@# repo deliberately does not install is the half that autostarts. Without
	@# this the first pull fails with a connection error and reads like a
	@# network problem rather than a service that was never started.
	@ollama ps >/dev/null 2>&1 || { echo "ollama server not running - run: brew services start ollama"; exit 1; }
	@# `pull` on a model already at the current digest is a manifest check and
	@# nothing else, so this is safe to re-run and is also how a model is updated.
	@# `|| exit 1` because a for loop exits with the status of its *last*
	@# iteration - without it a failed pull in the middle reports success.
	@for m in $(OLLAMA_MODELS); do echo "== $$m"; ollama pull "$$m" || exit 1; done
	@ollama list

.PHONY: ollama-start
ollama-start: ## start the ollama server, and again at every login
	@brew services start ollama

.PHONY: ollama-unload
ollama-unload: ## drop the loaded models out of RAM, keep the server running
	@# One line on purpose: an `exit 0` on a line of its own ends only that line.
	@ps=$$(ollama ps 2>/dev/null) || { echo "ollama server not running - nothing loaded"; exit 0; }; \
		for m in $$(echo "$$ps" | awk 'NR>1 {print $$1}'); do echo "== $$m"; ollama stop "$$m"; done

.PHONY: ollama-kill
ollama-kill: ## kill ollama hard - server, runners and the model in RAM; no autostart until ollama-start
	@# `brew services stop` also unregisters the login item, so it stays down.
	@# The runner that holds the model (llama-server, or `ollama runner`) can
	@# outlive a server that hangs, hence SIGKILL by exact process name - `-f`
	@# would match this recipe's own shell, whose command line says ollama.
	@-brew services stop ollama 2>/dev/null
	@-pkill -9 -x ollama; pkill -9 -x llama-server; true
	@pgrep -lx 'ollama|llama-server' || echo "ollama is down, RAM is free"

.PHONY: agent-docs
agent-docs: ## clone (or fast-forward) the upstream docs an agent should grep instead of recall
	@# Not part of `make apps`: other people's repositories, sparse-checked out
	@# to the documentation and nothing else, and a machine that never opens
	@# them never needs them. Re-running is how they are updated - except the
	@# pinned ones, which move when their `ref` in the conf does. The list is
	@# bin/agent-docs/repos.conf, and a section there is the whole of adding a
	@# source.
	@bin/agent-docs/clone.sh

##@ RSS feeds
#
# One list, shared/.config/feeds.opml, stowed into $HOME like any other dotfile and
# imported from there into whatever reader a machine has. OPML because that is
# the one format every reader imports and exports — it is Dave Winer's, not a
# standards body's, but universal adoption is what makes it the portable half.
#

.PHONY: rss
rss: ## add an RSS feed to the OPML list (prompts; reads the title off the feed)
	@# Prompted rather than `make rss URL=...`: a feed URL with a `&` in it has
	@# to be quoted on a command line and a paste into `read` does not, which is
	@# the difference between adding a feed and debugging a backgrounded job.
	@# The title is read from the feed when left empty, which also proves the URL
	@# resolves to a feed — see bin/rss/add.sh.
	@read -p "feed url: " u; [ -n "$$u" ] || { echo "nothing to add"; exit 0; }; \
	read -p "title [read from the feed]: " t; \
	./bin/rss/add.sh shared/.config/feeds.opml "$$u" "$$t"

##@ Dotfiles ($HOME) via GNU stow

.PHONY: stow restow relink unstow stow-backup stow-test agents-link
agents-link:
	@# The rules and the skills are not Claude Code's, they are every agent's, so
	@# they live at ~/.agents/<n> and ~/.claude/<n> is a symlink to it. Codex only
	@# scans ~/.agents/skills and has no setting to add a path; Claude Code only
	@# scans ~/.claude. Both loaders follow the symlink — checked on a real
	@# session before this went in, for rules and for skills separately.
	@# ponytail: a symlink inside ~/.claude/<n> is one stow put there, so dropping
	@# it is safe — stow recreates it at the new path on the very next line.
	@# No `##`: it runs as part of stow, it is not a target to reach for.
	@set -e; \
	for n in rules skills; do \
		l="$$HOME/.claude/$$n"; \
		if [ -L "$$l" ]; then continue; fi; \
		mkdir -p "$$HOME/.agents/$$n" "$$HOME/.claude"; \
		if [ -d "$$l" ]; then \
			for e in "$$l"/*; do \
				[ -e "$$e" ] || [ -L "$$e" ] || continue; \
				b=$$(basename "$$e"); \
				if [ -L "$$e" ]; then rm "$$e"; continue; fi; \
				test ! -e "$$HOME/.agents/$$n/$$b" \
					|| { echo "both ~/.claude/$$n/$$b and ~/.agents/$$n/$$b exist - merge by hand"; exit 1; }; \
				mv "$$e" "$$HOME/.agents/$$n/"; \
			done; \
			rmdir "$$l"; \
		fi; \
		ln -s "../.agents/$$n" "$$l"; \
	done

stow-backup:
	@# Move aside whatever the packages are about to collide with, so a real file
	@# in $$HOME is a note rather than an aborted install. The parsing this needs
	@# is a script with its own test, not eight escaped lines in a recipe — see
	@# bin/stow/backup.sh. No `##`: it runs as part of stow, it is not a target
	@# to reach for.
	@./bin/stow/backup.sh . shared
	@if [ -n '$(DEVICE_PKG)' ]; then ./bin/stow/backup.sh devices '$(DEVICE_PKG)'; fi
	@if [ -n '$(OS_PKG)' ]; then ./bin/stow/backup.sh os '$(OS_PKG)'; fi

stow: agents-link stow-backup ## symlink shared + device + os packages into $HOME (see README for first run)
	@command -v stow >/dev/null || { echo "stow not installed - run: make apps"; exit 1; }
	stow $(STOW_FLAGS) shared
	@# `if`, not `test && stow || echo`: with the latter a *failing stow* falls
	@# through to the echo and the target exits 0, reporting a conflict as
	@# "skipped".
	@if [ -n '$(DEVICE_PKG)' ]; then stow $(STOW_FLAGS) -d devices $(DEVICE_PKG); \
		else echo "no package for device '$(DEVICE)' - skipped"; fi
	@if [ -n '$(OS_PKG)' ]; then stow $(STOW_FLAGS) -d os $(OS_PKG); \
		else echo "no package for os '$(OS)' - skipped"; fi
	@echo "linked: shared $(DEVICE_PKG) $(OS_PKG)"

restow: agents-link stow-backup relink ## re-link after adding files, or after an app replaced a symlink
	@# relink last: make builds prerequisites left to right, and nothing here runs -j.

relink: ## link what is new in the repo, never moving a file aside - what each session start runs
	@# No stow-backup: a real file in the way stops stow rather than being
	@# renamed, because unattended nothing may vanish into a .bak. Moving files
	@# is `make restow`, run by someone watching its output.
	@command -v stow >/dev/null || { echo "stow not installed - run: make apps"; exit 1; }
	stow $(STOW_FLAGS) -R shared
	@# -R relinks what the package holds now, never what it held: a renamed skill
	@# leaves its old folder behind, a dangling link inside. ponytail: ~/.agents
	@# only, where renames happen; widen it when another package renames a file.
	@find "$$HOME/.agents" -type l ! -exec test -e {} \; -lname '*/shared/.agents/*' -print -delete
	@find "$$HOME/.agents" -mindepth 2 -type d -empty -delete
	@if [ -n '$(DEVICE_PKG)' ]; then stow $(STOW_FLAGS) -R -d devices $(DEVICE_PKG); fi
	@if [ -n '$(OS_PKG)' ]; then stow $(STOW_FLAGS) -R -d os $(OS_PKG); fi

unstow: ## remove the symlinks again
	stow $(STOW_FLAGS) -D shared
	@if [ -n '$(DEVICE_PKG)' ]; then stow $(STOW_FLAGS) -D -d devices $(DEVICE_PKG); fi
	@if [ -n '$(OS_PKG)' ]; then stow $(STOW_FLAGS) -D -d os $(OS_PKG); fi

stow-test: ## stow and unstow every package in the repo into a throwaway $HOME
	@# Every package, not only this host's: a PR opened from the Mac would
	@# otherwise never look at devices/t480, and a file added to two packages is
	@# only a conflict once stow sees them together.
	@# Nothing outside the temp home is touched, so this is safe on a real
	@# machine and on a runner. `ls`, because a package whose .stow-local-ignore
	@# stopped covering docs/ and system/ is silent otherwise — stow links them
	@# into $HOME and exits 0.
	@set -e; trap 'rm -rf "$$t"' EXIT; \
	for p in devices/* os/*; do \
		case $$p in devices/*) v="DEVICE=$${p#devices/} OS=";; *) v="DEVICE= OS=$${p#os/}";; esac; \
		echo "== $$p"; t=$$(mktemp -d); \
		HOME=$$t $(MAKE) -s stow $$v; \
		ls "$$t" | grep -qxE 'docs|system|patches|README.md' \
			&& { echo "$$p put a non-dotfile in \$$HOME - fix its .stow-local-ignore"; exit 1; } || true; \
		HOME=$$t $(MAKE) -s unstow $$v; rm -rf "$$t"; \
	done
	@# Once more with nothing overridden, so the DEVICE/OS detection this host
	@# uses is exercised too, not just the packages.
	@t=$$(mktemp -d); trap 'rm -rf "$$t"' EXIT; HOME=$$t $(MAKE) -s stow unstow
	@# The conflict-backup half is bin/stow/backup.test.sh, which bin-test runs.

##@ Shell

.PHONY: shell
shell: ## source this repo's .bashrc fragment from ~/.bashrc (idempotent)
	@# Sourced by absolute path, the way .gitconfig is included, rather than
	@# appended: a copy stops tracking the repo the moment the fragment changes,
	@# and the old append-once grep would report success while doing nothing.
	@grep -qF '$(CURDIR)/.bashrc' "$$HOME/.bashrc" \
		|| printf '\n. "%s/.bashrc"\n' '$(CURDIR)' >> "$$HOME/.bashrc"
	@# A sentence, not grep's raw hit: this one line is the whole output of the
	@# target, and "41:. \"/mnt/...\"" reads like a pipeline that leaked.
	@n=$$(grep -nF '$(CURDIR)/.bashrc' "$$HOME/.bashrc" | head -1 | cut -d: -f1); \
		echo "~/.bashrc:$$n sources $(CURDIR)/.bashrc"
	@grep -qF 'bash_aliases.d' "$$HOME/.bashrc" \
		&& echo "NOTE: an older copy of the fragment is still pasted into ~/.bashrc - delete that block, it shadows the repo" \
		|| true

##@ Machine files in 1Password
#
# What differs per machine and names a client (~/.ssh/config, the untracked
# ~/.claude/settings.local.json) cannot be stowed from this public repo, so it
# is kept in 1Password's dev-homelab vault instead: bin/1password/machine-files.ts.
#

.PHONY: machine-files-backup machine-files-restore
machine-files-backup: ## save this machine's ssh config and local Claude settings to 1Password (needs op signed in)
	@$(BUN) bin/1password/machine-files.ts backup $(MACHINE)

machine-files-restore: ## write them back from 1Password after a reinstall, MACHINE=<name> for another machine's
	@$(BUN) bin/1password/machine-files.ts restore $(MACHINE)

##@ Hostname

.PHONY: hostname
hostname: ## name this install from bin/hostname/names.conf (Linux; asks for root)
	@# DEVICE is passed in, so `make hostname DEVICE=x1` overrides it the way it
	@# does for stow. The os id is read by the script: see names.conf for why it
	@# is the raw /etc/os-release ID rather than the os/ package name.
	@./bin/hostname/set.sh apply '$(DEVICE)'

##@ SSH server

.PHONY: sshd
sshd: ## Arch and macOS: sshd with key login only, reachable over Tailscale only, for Rex (asks for root)
	@# Skipped on any other system: Windows has its own in os/windows/apply.ps1.
	@bash bin/sshd/sshd.sh apply

##@ Omarchy

.PHONY: omarchy
omarchy: ## add, pin, patch and enable the shell plugins in os/arch/install-plugins.sh, then restart the shell (after stow)
	@# By path, not os/$(OS)/: plugins are an Omarchy thing, not an Arch one, and
	@# $(OS) is whichever userland is booted. The script skips itself where there
	@# is no omarchy, so running this on the Kubuntu half is a no-op.
	@bash os/arch/install-plugins.sh
	@# Always: an edit to a stowed plugin changes nothing the script can see, and
	@# a plugin reload has been seen to keep the old code.
	@if command -v omarchy >/dev/null; then omarchy restart shell; fi

##@ Claude Code
#
# The MCP servers are stowed like any other dotfile. Two of the values they
# read cannot be: the Azure DevOps slug names an employer, the tailnet name is
# private, and this repo is public. See .docs-llm/mcp-servers.md.
#

.PHONY: brain
brain: ## ask where the brain is checked out (cloning it if missing), save it as BRAIN_DIR
	@bash bin/agents/brain-dir.sh

.PHONY: claude
claude: ## register the user-scope MCP servers, then set the machine-local values they read (Azure DevOps org, Forgejo URL)
	@DEVICE=$(DEVICE) $(BUN) bin/mcp/user-servers.ts install
	@# The ArtCraft server's gateway only answers with the suite's AI-MCP flag on.
	@./bin/artcraft/flags.sh
	@# A shell drop-in rather than ~/.claude/settings.local.json, because the
	@# expansion in the `sh -c` entries reads the process environment and the settings
	@# `env` block does not feed it. Both .bashrc and os/macos/.zshrc glob that
	@# directory, so one file covers both shells, and a file this repo does not
	@# track is one `make restow` cannot overwrite.
	@f="$(LOCAL_ENV)"; \
	was=$$(sed -n 's/^export AZDO_ORG=//p' "$$f" 2>/dev/null); \
	read -p "Azure DevOps org [$${was:-unset}]: " o; o="$${o:-$$was}"; \
	if [ -z "$$o" ]; then echo "left unset - the azure-devops server exits before npx runs"; exit 0; fi; \
	mkdir -p "$$(dirname "$$f")"; \
	[ -s "$$f" ] || echo '# Machine-local and untracked on purpose - see .docs-llm/mcp-servers.md' > "$$f"; \
	tmp=$$(mktemp); grep -v '^export AZDO_ORG=' "$$f" > "$$tmp"; \
	echo "export AZDO_ORG=$$o" >> "$$tmp"; mv "$$tmp" "$$f"; \
	grep -H '^export AZDO_ORG=' "$$f"
	@# forgejo-mcp is remote now, but opencode reads its URL and client ID from
	@# the environment, the same way the stdio guards read AZDO_ORG. Written here
	@# so `make claude` is the one place a new machine gets its MCP values.
	@f="$$HOME/.config/bash_aliases.d/99-local.sh"; \
	t=$$(tailscale status --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin).get("MagicDNSSuffix","").rstrip("."))' 2>/dev/null); \
	if [ -z "$$t" ]; then echo "forgejo: Tailscale is not running - FORGEJO_MCP_URL left unset"; exit 0; fi; \
	mkdir -p "$$(dirname "$$f")"; \
	[ -s "$$f" ] || echo '# Machine-local and untracked on purpose - see .docs-llm/mcp-servers.md' > "$$f"; \
	tmp=$$(mktemp); grep -vE '^export FORGEJO_MCP_(URL|CLIENT_ID)=' "$$f" > "$$tmp"; \
	echo "export FORGEJO_MCP_URL=https://forgejo-mcp.$$t/mcp" >> "$$tmp"; \
	echo "export FORGEJO_MCP_CLIENT_ID=forgejo-mcp-$(DEVICE)" >> "$$tmp"; \
	mv "$$tmp" "$$f"; chmod 600 "$$f"; \
	grep -H '^export FORGEJO_MCP_' "$$f"
	@# A Forgejo token from before the MCP moved to the Pi: nothing reads it now,
	@# and a bearer token in a file every shell sources is what that move removed.
	@f="$(LOCAL_ENV)"; \
	if grep -q '^export FORGEJO_ACCESS_TOKEN=' "$$f" 2>/dev/null; then \
		tmp=$$(mktemp); grep -v '^export FORGEJO_ACCESS_TOKEN=' "$$f" > "$$tmp"; mv "$$tmp" "$$f"; chmod 600 "$$f"; \
		echo "$$f: FORGEJO_ACCESS_TOKEN removed; revoke it at https://git.insuit.cz/user/settings/applications"; fi
	@echo "open a new shell, then: claude mcp list | grep -E 'azure-devops|forgejo'"

.PHONY: claude-sandbox claude-sandbox-test
docker-loopback: ## make 127.0.0.1 the Docker daemon's default for a published port (Linux asks for root)
	@# Under the docker-compose rule, not instead of it: a compose file still says
	@# 127.0.0.1: itself, because it also runs on machines without this.
	@./bin/docker/loopback.sh

claude-sandbox: ## run a Claude Code scenario in a container: SCENARIO=<dir> [MODE=p|tty|both] (needs Docker)
	@# What a hook, rule or setting really does to a session, without touching
	@# this machine's $$HOME or a real API. See bin/claude-sandbox/README.md.
	@test -n "$(SCENARIO)" || { echo "usage: make claude-sandbox SCENARIO=bin/claude-sandbox/scenarios/late-rule"; exit 1; }
	@bin/claude-sandbox/run.sh "$(SCENARIO)" $(or $(MODE),p)

claude-sandbox-test: ## build the sandbox image and run its example scenario (needs Docker)
	@# Not in `qa`: building downloads Claude Code. bin-test runs the same test
	@# but only where the image already exists.
	@docker info >/dev/null 2>&1 || { echo "claude-sandbox-test skipped (docker not running)"; exit 0; }
	@CLAUDE_SANDBOX_BUILD=1 bash bin/claude-sandbox/run.test.sh

##@ Development
#
# What day-to-day work on any repo needs from this machine, as opposed to
# setting the machine up.
#
# Dev servers an agent started in a worktree and never stopped. They outlive
# the session, reparent to init and keep holding their port and their memory.
# The script also runs as a Claude Code SessionEnd hook (--hook), so that a
# session ending in a worktree takes its own servers with it.
#

.PHONY: dev-server-kill
dev-server-kill: ## list the dev servers agents left in worktrees; kill with DIR=<worktree> or ALL=1
	@# Bare, it only lists: a mistyped DIR= must not turn into "all of them",
	@# and some of what is listening belongs to a session still at work.
	@./bin/agents/kill-dev-servers.sh $(if $(DIR),"$(DIR)",$(if $(ALL),--all,--list --all))

.PHONY: worktree-sweep
worktree-sweep: ## remove a repo's finished agent worktrees, asking which repo; DIR=<repo> skips the question, LIST=1 only lists
	@# The same sweep the post-checkout hook runs, for a repo with no new worktree coming.
	@# A hook or a script passes DIR=; only a person at a terminal is asked.
	@dir="$(DIR)"; [ -n "$$dir" ] || { [ -t 0 ] || { echo "no terminal to ask on: pass DIR=<repo>"; exit 1; }; \
		read -rep "repo: " dir; }; dir=$${dir/#\~/$$HOME}; \
	[ -d "$$dir" ] || { echo "no such directory: $$dir"; exit 1; }; \
	./bin/git/worktree-sweep.sh $(if $(LIST),--list) "$$dir"

##@ JetBrains IDEs
#
# See bin/jetbrains/README.md for why this is a script, not stow
#

.PHONY: jetbrains
jetbrains: ## set the JVM options this repo owns in every JetBrains config dir
	./bin/jetbrains/vmoptions.sh
	@# The plugin half has no script to run: .idea/externalDependencies.xml makes
	@# the IDE offer to install the lot, and plugins are per IDE, not per project.
	@echo
	@echo "plugins: open $(CURDIR) in the IDE and accept the 'required plugins' prompt"

##@ Zed
#
# Zed installs what auto_install_extensions lists; its UI never writes there
#

.PHONY: zed-extensions
zed-extensions: ## open a pull request adding every extension installed in Zed here to its settings
	@# Through mise, so the gh it opens the pull request with is the pinned one.
	@mise x -- bun bin/zed/extensions.ts sync

##@ Google Chrome
#
# The toggles Google does not sync, see bin/chrome/prefs.sh
#

.PHONY: chrome
chrome: ## apply the Chrome settings that do not sync (vertical tabs, side panel, memory saver)
	./bin/chrome/prefs.sh

.PHONY: chrome-extensions
chrome-extensions: ## offer the extensions in bin/chrome/extensions.txt to Chrome
	./bin/chrome/extensions.sh

##@ macOS System Settings
#
# The panes stow cannot reach, see bin/macos/defaults.sh
#

.PHONY: macos macos-hosts macos-touchid macos-xcode macos-spotlight-off macos-spotlight-on
macos: ## apply the macOS settings this repo owns (menu bar, Dock, Finder, trackpad, file associations)
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }; ./bin/macos/defaults.sh
	@# Its own script and not a `defaults write` line: the associations live in one
	@# array that has to be merged, not overwritten. See bin/macos/file-associations.sh.
	@[ "$$(uname -s)" = Darwin ] || exit 0; ./bin/macos/file-associations.sh

macos-hosts: ## install /etc/hosts from os/macos/system (root; prints the diff first)
	@# A replace, not a merge: a line some installer added to /etc/hosts and the
	@# repo does not have is gone after this. The diff is printed before sudo asks,
	@# so that is the moment to stop and commit the line instead.
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }; \
	diff -u /etc/hosts os/macos/system/etc/hosts && { echo "already in place: /etc/hosts"; exit 0; }; \
	sudo install -m 644 -o root -g wheel os/macos/system/etc/hosts /etc/hosts && sudo killall -HUP mDNSResponder

macos-touchid: ## authenticate sudo with Touch ID (root-owned, so its own target)
	@# There is no System Settings toggle for this: the Touch ID pane covers the
	@# login window and Apple Pay, and sudo is PAM only. Apple ships the line
	@# commented out in a template that survives OS updates, so this uncomments
	@# that rather than writing a PAM file of its own.
	@# Not folded into `make macos`, which writes nothing outside $$HOME and asks
	@# for no password — this is the one thing here that needs root.
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }; \
	t=/etc/pam.d/sudo_local.template; f=/etc/pam.d/sudo_local; \
	if [ -f "$$f" ] && grep -q '^auth.*pam_tid.so' "$$f"; then echo "already enabled: $$f"; exit 0; fi; \
	[ -f "$$t" ] || { echo "no $$t - needs macOS 14 or newer"; exit 1; }; \
	tmp=$$(mktemp); sed 's/^#auth\(.*pam_tid\.so\)/auth\1/' "$$t" > "$$tmp"; \
	grep -q '^auth[[:space:]]*sufficient[[:space:]]*pam_tid\.so' "$$tmp" \
		|| { rm -f "$$tmp"; echo "the template is not what this expects - enable it by hand"; exit 1; }; \
	echo "sudo is about to be reconfigured - keep this terminal open until it is verified"; \
	sudo install -m 444 -o root -g wheel "$$tmp" "$$f"; rm -f "$$tmp"; \
	cat "$$f"; \
	sudo -k; echo "now run any sudo command - it should ask for a fingerprint"

macos-xcode: ## point xcode-select at Xcode.app instead of the Command Line Tools (root)
	@# The CLT answer xcodebuild and simctl with an error, so anything building
	@# for iOS needs the full app selected. Xcode itself comes from the Brewfile.
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }; \
	[ -d /Applications/Xcode.app ] || { echo "no /Applications/Xcode.app - run make apps first"; exit 1; }; \
	[ "$$(xcode-select -p)" = /Applications/Xcode.app/Contents/Developer ] && echo "already selected: Xcode.app" || sudo xcode-select -s /Applications/Xcode.app

macos-spotlight-off: ## stop indexing files on the data volume (root; see landsman/config#82)
	@# There is no per-folder switch, which is the whole reason this is a volume
	@# and not ~/projects. `man mdutil`, `man mds`, `man mdimport` and `man
	@# mdfind` between them say nothing about exclusions — a volume is the only
	@# granularity Apple documents. The two things that look like alternatives
	@# were both tried here first: `.metadata_never_index` dropped in the folder
	@# changed nothing (a file created after it was in `mdfind` fifteen seconds
	@# later), and the Privacy list in System Settings does work but lives in
	@# /System/Volumes/Data/.Spotlight-V100/VolumeConfiguration.plist, which TCC
	@# hides even from root — PlistBuddy reports "File Doesn't Exist" for a file
	@# `sudo mdutil -P` prints happily. Scripting that one needs Full Disk Access
	@# handed to whichever terminal runs it, and it is undocumented besides.
	@#
	@# The cost is Finder's "This Mac" search and anything else that asks
	@# Spotlight for a file; app results (Mail, Notes, Messages) come from
	@# CoreSpotlight and are expected to survive — check, the first time.
	@# What it buys: on 2026-08-12 the vnode table filled up while mds reindexed
	@# a monorepo behind several coding agents, every mmapped page after that
	@# faulted with SIGBUS, launchd took one and the kernel panicked.
	@#
	@# Not part of `make macos`, which writes nothing outside $$HOME and asks for
	@# no password — same reason macos-touchid is its own target.
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }
	sudo mdutil -i off -d /System/Volumes/Data
	@echo "reverse with: make macos-spotlight-on"

macos-spotlight-on: ## index files again (rebuilds what it missed — hours of load)
	@# The slow half, and the one to run on purpose rather than to undo a typo:
	@# everything that changed while indexing was off is reindexed, which is the
	@# load the target above exists to avoid.
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }
	sudo mdutil -i on /System/Volumes/Data

.PHONY: macos-vnode-watch macos-vnode-watch-off
macos-vnode-watch: ## sample the vnode free list as root, tracing a burst with fs_usage (root; see landsman/config#82)
	@# The user-level half of this needs no password and is stowed like any other
	@# dotfile — os/macos/Library/LaunchAgents. This target is only for the one
	@# thing that half cannot do.
	@#
	@# What root buys: fs_usage is the only interface that reports open() rate per
	@# process. The 2026-09-08 capture is what settled it — 120851 vnodes consumed
	@# in 61 seconds while the largest change in any process's open-file count was
	@# +1 — so every lsof-based reading in that issue has been watching holders
	@# while the cause is touches. What it costs: a diagnostic running as root
	@# indefinitely. Reverse it with macos-vnode-watch-off.
	@#
	@# The script is copied to /usr/local/bin root:wheel rather than run from the
	@# stowed path, because a root job exec'ing a file the user can rewrite is a
	@# privilege escalation, not a monitor. That also means this target is what
	@# updates it — a `make restow` does not.
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }
	@# Both halves would sample and both would write. The agent goes first.
	@launchctl bootout gui/$$(id -u)/local.vnode-watch 2>/dev/null || true
	sudo install -d -m 755 -o root -g wheel /usr/local/var/log/vnode-watch
	sudo install -m 755 -o root -g wheel os/macos/.local/bin/vnode-watch.sh /usr/local/bin/vnode-watch.sh
	sudo install -m 644 -o root -g wheel \
		os/macos/system/Library/LaunchDaemons/local.vnode-watch.plist \
		/Library/LaunchDaemons/local.vnode-watch.plist
	@# bootout first so re-running this picks up a changed script or plist.
	@sudo launchctl bootout system/local.vnode-watch 2>/dev/null || true
	sudo launchctl bootstrap system /Library/LaunchDaemons/local.vnode-watch.plist
	@echo "logs: /usr/local/var/log/vnode-watch/ - fsusage.log only fills on a burst"

macos-vnode-watch-off: ## stop the root sampler and put the user-level one back
	@[ "$$(uname -s)" = Darwin ] || { echo "macOS only - skipped"; exit 0; }
	@sudo launchctl bootout system/local.vnode-watch 2>/dev/null || true
	sudo rm -f /Library/LaunchDaemons/local.vnode-watch.plist /usr/local/bin/vnode-watch.sh
	@# The logs are the point of having run it, so they stay. Delete them by hand.
	@launchctl bootstrap gui/$$(id -u) "$$HOME/Library/LaunchAgents/local.vnode-watch.plist" \
		2>/dev/null && echo "user-level sampler back" \
		|| echo "no user-level sampler to restore - run: make restow"

##@ Call recording
#
# OBS records a call without touching its audio, whisper.cpp transcribes it; how to use it
# and what it installs is in bin/calls/README.md
#

.PHONY: record-init record record-stop record-transcribe
record-init: ## install OBS, whisper.cpp with its models (4.7 GB) and the FluidAudio diarizer (built with Xcode), set them up to record and transcribe calls, give loose recordings a folder each (quits OBS)
	@$(BUN) bin/calls/record/record.ts setup && $(BUN) bin/calls/transcribe/transcribe.ts setup

record: ## record a call until Ctrl+C, then name and save it with its Calendar event: asks audio or video, Enter = audio (MODE=video skips it)
	@$(BUN) bin/calls/record/record.ts start $(MODE)

record-stop: ## stop a recording whose terminal was closed, name it (NAME=… skips it), save to ~/Recordings
	@$(BUN) bin/calls/record/record.ts stop "$(NAME)"

record-transcribe: ## transcribe a recording picked in television (type 202610 for October), or FILE=…, into a .txt beside it, Me/Them 1/Them 2…, then file it in the brain with Claude (MODEL=precise, SPOKEN=cs, ICS=event.ics, invite.eml or an ical:// link, SPEAKERS=3 voices on the other side, BRAIN=n)
	@$(BUN) bin/calls/transcribe/transcribe.ts run "$(FILE)"

# Only the macOS variant exists. Linux comes later, Windows likely never, and
# both fail the same way rather than skip, since the file asked for would
# silently never appear.
SPEAK_MACOS_ONLY = [ "$$(uname -s)" = Darwin ] || { echo "make speak: not implemented on $$(uname -s) yet, only on macOS"; exit 1; }

speak: ## read FILE=notes.txt aloud into notes.m4a with my Personal Voice (asks access once): OUT=… elsewhere, VOICE=… another voice (macOS only so far)
	@$(SPEAK_MACOS_ONLY)
	@test -n "$(FILE)" || { echo "FILE=<text file> is required"; exit 1; }
	@swift bin/speak/macos/speak.swift "$(FILE)" "$(OUT)" "$(VOICE)"

speak-voices: ## list the voices make speak can use, Personal Voice first (macOS only so far)
	@$(SPEAK_MACOS_ONLY)
	@swift bin/speak/macos/speak.swift voices

##@ GIT config
#
# The private half of the commit signing key, as a 1Password secret reference.
# A reference is a pointer, not a secret: it reads nothing without an unlocked
# `op` signed in to my account, which is what lets it sit in a public repo —
# and the vault is its id rather than its name, so it says even less. The key
# itself, and an `op` service account token, never belong here.
#
SIGNING_KEY_REF = op://uda246doh2wzgveiq5xoqwppc4/landsman_git_signing/private key

.PHONY: git git-config-test git-config-format
git: ## set up this machine: hook in .gitconfig, set email, set up commit signing
	@git config --global --get-all include.path | grep -qxF '$(CURDIR)/.gitconfig' \
		|| git config --global --add include.path '$(CURDIR)/.gitconfig'
	@# The default is what the machine already has, not a value out of
	@# .gitconfig: that file is included and carries no address any more (see
	@# the comment at the top of it), and showing the live one makes a re-run
	@# say what is set rather than offering something to overwrite it with.
	@read -p "email [$$(git config --global user.email)]: " e; \
		[ -z "$$e" ] || git config --global user.email "$$e"
	@# Signing goes through the *agent*, not the key file: with a .pub as
	@# user.signingkey, `ssh-keygen -Y sign` asks ssh-agent for the private
	@# half, and only falls back to reading the file — and prompting — when the
	@# agent has not got it. macOS starts every login with an empty agent, so
	@# --apple-use-keychain puts the passphrase in the login Keychain here and
	@# os/macos/.zshrc loads it back from there. Idempotent, and silent once
	@# stored. Darwin only: the flag is Apple's, and the Linux boxes unlock
	@# their agent through the desktop keyring instead. Not fatal when it
	@# fails — a Ctrl-C at the passphrase prompt leaves the rest of the signing
	@# setup worth writing — but it says so, because the symptom otherwise
	@# arrives a reboot later and looks like the config never worked.
	@# The *effective* address, not the global one, because an include that
	@# sets user.email would shadow it and the commits would carry that instead.
	@# The `*` arm catches a machine still carrying the old placeholder in its
	@# own global config, where nothing here can reach it.
	@# The `op read` above: `?ssh-format=openssh` because an SSH-key item reads
	@# back as PKCS#8 without it, which ssh-keygen and ssh-add both refuse and
	@# which looks like a corrupt key rather than a wrong format. Into a mktemp
	@# with 600 from the start and only moved into place once ssh-keygen has
	@# parsed it, so a half-read or a refused unlock cannot leave a truncated
	@# key where the next run would trust it. The public half is derived rather
	@# than read a second time. Only for the default path: a key named on the
	@# prompt is not what that reference points at.
	@email="$$(git config user.email)"; \
		case "$$email" in \
			"") echo "no user.email - run this target again and give one"; exit 1;; \
			*"*"*) echo "user.email is still the placeholder '$$email' - fix it in $$(git config --show-origin --get user.email | cut -f1)"; exit 1;; \
		esac; \
		if [ "$$email" != "$$(git config --global user.email)" ]; then \
			echo "warning: user.email is '$$email', not the global '$$(git config --global user.email)'"; \
			echo "  something read after the global config is setting it: $$(git config --show-origin --get user.email | cut -f1)"; \
		fi; \
		default="$$HOME/.ssh/landsman_git_signing.pub"; \
		read -p "signing key [$$default]: " k; k="$${k:-$$default}"; \
		priv="$${k%.pub}"; \
		if [ ! -f "$$priv" ] && [ "$$priv" = "$${default%.pub}" ] && command -v op >/dev/null; then \
			echo "no key at $$priv - reading it from 1Password"; \
			t=$$(mktemp); chmod 600 "$$t"; \
			if op read "$(SIGNING_KEY_REF)?ssh-format=openssh" > "$$t" 2>/dev/null \
				&& ssh-keygen -y -f "$$t" >/dev/null 2>&1; then \
				mv "$$t" "$$priv"; chmod 600 "$$priv"; \
				[ -f "$$k" ] || ssh-keygen -y -f "$$priv" > "$$k"; \
			else rm -f "$$t"; echo "op could not read it - 'op signin' first, or restore the key by hand"; fi; \
		fi; \
		if [ ! -f "$$priv" ]; then \
			echo "no key at $$priv"; \
			echo "restore it from 1Password, chmod 600 it, then run make git again"; \
			exit 1; \
		fi; \
		if [ "$$(uname -s)" = Darwin ]; then ssh-add --apple-use-keychain "$$priv" \
			|| echo "passphrase not stored - commits will keep prompting, rerun make git"; fi; \
		signers="$$HOME/.ssh/allowed_signers"; \
		git config --global user.signingkey "$$k"; \
		git config --global gpg.ssh.allowedSignersFile "$$signers"; \
		touch "$$signers"; \
		line="$$email $$(cut -d" " -f1,2 "$$k")"; \
		grep -qxF "$$line" "$$signers" || echo "$$line" >> "$$signers"; \
		echo; echo "add as a *signing* key at https://github.com/settings/ssh/new :"; \
		cat "$$k"
	@# The include above also switches on the forbidden-names hook, which
	@# refuses *every* commit in *every* repo while the list it reads is
	@# missing. So the state of that file is reported here, where the machine is
	@# being set up, rather than discovered an hour later as a refused commit in
	@# some unrelated repo with a message about cloning a brain.
	@# Deliberately not created empty: an empty list matches nothing and passes
	@# everything, which is the one outcome the hook exists to prevent. It is
	@# tracked in the brain, so cloning the brain brings it. See
	@# shared/.agents/rules/where-repos-live.md.
	@# A warning, not a failure: the email and signing set up above are worth
	@# keeping even on a machine whose brain is not restored yet.
	@b=$$(bash bin/agents/brain-dir.sh get); f="$$b/private-names.txt"; \
		if [ -z "$$b" ]; then echo "forbidden names: BRAIN_DIR is not set - every commit will be refused until make brain"; \
		elif [ -f "$$f" ]; then echo "forbidden names: $$f ($$(grep -cvE '^[[:space:]]*(#|$$)' "$$f") entries)"; \
		else echo "forbidden names: $$f is MISSING - every commit will be refused until it is there"; \
			echo "  clone the brain into $$b, or point BRAIN_DIR at its checkout with make brain"; fi
	@git config --list --show-scope

git-config-test: ## check .gitconfig parses and is tab-indented
	@# validate
	@git --no-pager config -f .gitconfig --list >/dev/null
	@# format
	@tmp=$$(mktemp); sed -E 's/^[[:space:]]+/\t/' .gitconfig > $$tmp; \
	  diff -u .gitconfig $$tmp || { echo "run: make git-config-format"; rm $$tmp; exit 1; }; \
	  rm $$tmp

git-config-format: ## reindent .gitconfig with tabs
	sed -i -E 's/^[[:space:]]+/\t/' .gitconfig

##@ Auto-pull
#
# Every 5 minutes, the repos in bin/git/auto-pull.conf are fast-forwarded to
# their remote; what it keeps and what it skips is in bin/git/auto-pull.sh.
#

.PHONY: git-auto-pull
git-auto-pull: ## say whether the repos in bin/git/auto-pull.conf are fast-forwarded every 5 minutes, and offer to turn it on or off
	@bin/git/auto-pull.sh toggle

.DEFAULT_GOAL := help

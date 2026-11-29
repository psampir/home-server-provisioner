# Load user overrides if present (see .env.example)
-include .env

# Export variables so scripts and Ansible can access them.
# Only export non-empty values to avoid Ansible interpreting empty paths.
export SSH_PUBKEY_FILE
export VM_CPUS
export VM_MEMORY
export INCUS_IMAGE
export BOOTSTRAP_USER
ifneq ($(strip $(ANSIBLE_PRIVATE_KEY_FILE)),)
export ANSIBLE_PRIVATE_KEY_FILE
endif

# --- Environment selection ---
#
# Every environment lives under configs/<ENV>/ and ships:
#   inventory/   Ansible inventory (hosts.yml, group_vars/, host_vars/)
#   stacks/      Docker Compose stacks (consumed by compose_deploy role)
#   dotfiles/    Files synced to admin user (consumed by admin_dotfiles role)
#   .vault_pass  Ansible Vault password (mode 600, gitignored)
#
# Defaults to `prod`; override with `make <target> ENV=prod2` etc.
ENV ?= prod
LIMIT ?=
LIMIT_FLAG = $(if $(strip $(LIMIT)),--limit $(LIMIT),)
TAGS ?=
TAGS_FLAG = $(if $(strip $(TAGS)),--tags '$(TAGS)',)
# A tagged run is a targeted re-run; skip the WireGuard key maintenance
# (wireguard-keys can create and commit vault changes).
PROVISION_DEPS = $(if $(strip $(TAGS)),,wireguard-keys)
ENV_DIR = configs/$(ENV)
INVENTORY = $(ENV_DIR)/inventory
VAULT_FILE ?= $(INVENTORY)/group_vars/all/vault.yml

# Exported so roles that need to know which env they're running against
# (e.g. local_ssh_config writes per-env files) can read it without
# relying on Ansible magic vars that aren't always set on localhost plays.
export HSP_ENV = $(ENV)

# Always point Ansible at the per-env vault password file. The file may not
# exist yet (e.g. before `make vault-init`); commands that need it will fail
# loudly with a clear ansible-vault error in that case.
export ANSIBLE_VAULT_PASSWORD_FILE = $(ENV_DIR)/.vault_pass

# Extra flags injected by targets (e.g. test-bootstrap clears -kK).
BOOTSTRAP_FLAGS ?= -kK
WG_KEYS_FLAGS ?=

# --- Ansible ---

.PHONY: bootstrap provision stacks wireguard-keys wireguard-render ssh-config host plan notify-test

bootstrap: ## First run on fresh hosts (ENV=prod by default)
	ansible-playbook playbooks/bootstrap.yml -i $(INVENTORY) -e 'ansible_user={{ bootstrap_user }}' $(BOOTSTRAP_FLAGS) $(LIMIT_FLAG)

provision: $(PROVISION_DEPS) ## Run full site playbook (ENV=prod by default; TAGS=<tag,...> for a subset)
	ansible-playbook playbooks/site.yml -i $(INVENTORY) $(LIMIT_FLAG) $(TAGS_FLAG)

stacks: ## Deploy Docker Compose stacks and their monitoring (ENV=prod; LIMIT=<host,host>; TAGS=<tag,...>)
	ansible-playbook playbooks/stacks.yml -i $(INVENTORY) $(LIMIT_FLAG) $(TAGS_FLAG)

ssh-config: ## Regenerate the local ~/.ssh/config.d entry for ENV
	ansible-playbook playbooks/site.yml -i $(INVENTORY) --limit localhost

host: ## Show inventory variables for HOST, with secrets redacted
	@test -n "$(HOST)" || { echo "usage: make host HOST=<name>"; exit 2; }
	@ansible-inventory -i $(INVENTORY) --host $(HOST) | scripts/show-host-vars.py

plan: ## List the tasks the playbook would run for LIMIT (TAGS=<tag,...>)
	ansible-playbook playbooks/site.yml -i $(INVENTORY) $(LIMIT_FLAG) $(TAGS_FLAG) --list-tasks

wireguard-keys: ## Generate/prune WireGuard client keys (vaulted, auto-committed)
	scripts/wg-ensure-keys.py --inventory $(INVENTORY) $(WG_KEYS_FLAGS)

wireguard-render: ## Render build/$(ENV)/wireguard/<client>.{conf,png} for distribution (sensitive!)
	ansible-playbook playbooks/wireguard_clients.yml -i $(INVENTORY)

notify-test: ## Send a hsp-notify smoke test from HOST=<host> (defaults to all servers)
	@host="$${HOST:-servers}"; \
	echo "Sending hsp-notify smoke test from $$host (ENV=$(ENV))..."; \
	ansible "$$host" -i $(INVENTORY) -b -m shell \
		-a 'hsp-notify --priority default --tags hsp,smoke-test \
			"hsp-notify smoke test from {{ inventory_hostname }}" \
			"Triggered by make notify-test on $$(date -Is). If you see this on your phone, the notifications role is wired up correctly."'

# --- Vault (secrets) ---

.PHONY: vault-init vault-edit vault-view vault-rekey vault-encrypt vault-decrypt

vault-init: ## Create $(ENV_DIR)/.vault_pass (prompts for password, chmod 600)
	@target="$(ENV_DIR)/.vault_pass"; \
	if [ -e "$$target" ] && [ ! -L "$$target" ]; then \
		echo "$$target already exists; refusing to overwrite."; exit 1; \
	fi; \
	mkdir -p "$$(dirname $$target)"; \
	stty -echo; printf "New vault password for ENV=$(ENV): "; read pw; stty echo; echo; \
	printf "%s" "$$pw" > "$$target"; \
	chmod 600 "$$target"; \
	echo "Wrote $$target (mode 600, gitignored)."

vault-edit: ## Edit (and encrypt on first save) $(VAULT_FILE)
	ansible-vault edit $(VAULT_FILE)

vault-view: ## View $(VAULT_FILE) without decrypting to disk
	ansible-vault view $(VAULT_FILE)

vault-encrypt: ## Encrypt a plain-text vault file in place (one-time)
	ansible-vault encrypt $(VAULT_FILE)

vault-decrypt: ## Decrypt $(VAULT_FILE) to plain text in place (DANGEROUS)
	ansible-vault decrypt $(VAULT_FILE)

vault-rekey: ## Re-encrypt $(VAULT_FILE) with a new password (updates .vault_pass)
	@old="$(ENV_DIR)/.vault_pass"; new="$$(mktemp)"; \
	trap 'stty echo; rm -f "$$new"' 0 1 2 3 15; \
	stty -echo; \
	printf "New vault password for ENV=$(ENV): "; read -r pw; echo; \
	printf "Confirm new vault password: "; read -r pw2; echo; \
	stty echo; \
	if [ -z "$$pw" ]; then echo "Empty password; aborting."; exit 1; fi; \
	if [ "$$pw" != "$$pw2" ]; then echo "Passwords do not match; aborting."; exit 1; fi; \
	printf "%s" "$$pw" > "$$new"; chmod 600 "$$new"; \
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-vault rekey \
		--vault-password-file "$$old" \
		--new-vault-password-file "$$new" \
		"$(VAULT_FILE)"; \
	mv "$$new" "$$old"; chmod 600 "$$old"; \
	trap - 0 1 2 3 15; \
	echo "Rekeyed $(VAULT_FILE); updated $$old"

# --- Local tests (no VMs, no Docker) ---

.PHONY: test-local test-makefile test-compose-deploy test-vault-rekey test-borgmatic test-borg-repo test-ssh-config test-gatus test-caddy test-dnsmasq test-disk-check test-boot-check test-olivetin-agent test-image-updates test-needrestart-notify test-notify-failure test-notifications

test-local: test-makefile test-compose-deploy test-vault-rekey test-borgmatic test-borg-repo test-ssh-config test-gatus test-caddy test-dnsmasq test-disk-check test-boot-check test-docker-health test-docker-prune test-image-updates test-nut-notify test-login-notify test-gatus-heartbeat test-update-report test-auto-updates test-reboot-notify test-needrestart-notify test-notify-failure test-notifications test-host-ops test-olivetin-agent test-db-dump ## Run fast local tests

test-makefile: ## Test Makefile target wiring
	python3 tests/test_makefile.py

test-compose-deploy: ## Test compose_deploy .j2 rendering and conflict guardrail
	python3 tests/test_compose_deploy.py

test-vault-rekey: ## Test vault-rekey on a temporary environment
	python3 tests/test_vault_rekey.py

test-borgmatic: ## Test borgmatic host override, lz4 and OnFailure placement
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory.yml tests/borgmatic.yml

test-borg-repo: ## Test borg_repo integrity check templates
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory.yml tests/borg_repo.yml

test-ssh-config: ## Test generated SSH aliases (VPN first, LAN alias)
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory_ssh.yml tests/ssh_config.yml

test-gatus: ## Test Gatus config, service and alerting templates
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory.yml tests/gatus.yml

test-caddy: ## Test per-host Caddy source selection
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory_ssh.yml tests/caddy.yml

test-dnsmasq: ## Test the dnsmasq rebind unit and config templates
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory.yml tests/dnsmasq.yml

test-disk-check: ## Test hsp-disk-check thresholds, dedup and recovery
	python3 tests/test_disk_check.py

test-docker-health: ## Test hsp-docker-health container evaluation and push
	python3 tests/test_docker_health.py

test-docker-prune: ## Test hsp-docker-prune image and cache filters
	python3 tests/test_docker_prune.py

test-image-updates: ## Test the Docker image update digest and registry client
	python3 tests/test_image_updates.py

test-nut-notify: ## Test the UPS event to ntfy priority mapping
	python3 tests/test_nut_notify.py

test-login-notify: ## Test the PAM login classification and filtering
	python3 tests/test_login_notify.py

test-gatus-heartbeat: ## Test the Gatus dead man's switch ping
	python3 tests/test_gatus_heartbeat.py

test-update-report: ## Test the monthly package update report
	python3 tests/test_update_report.py

test-auto-updates: ## Test the unattended-upgrades security origin
	python3 tests/test_auto_updates.py

test-reboot-notify: ## Test hsp-reboot-notify scheduled-shutdown handling
	python3 tests/test_reboot_notify.py

test-needrestart-notify: ## Test needrestart alert dedup and repeat interval
	python3 tests/test_needrestart_notify.py

test-notify-failure: ## Test the unit-failure notification wrapper
	python3 tests/test_notify_failure.py

test-notifications: ## Test the unit-failure notification template
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory.yml tests/notifications.yml

test-host-ops: ## Test the OliveTin host operation wrappers
	python3 tests/test_host_ops.py

test-boot-check: ## Test the post-boot mount and Docker bind checks
	python3 tests/test_boot_check.py

test-olivetin-agent: ## Test the generated OliveTin sudoers file
	python3 tests/test_olivetin_agent.py

test-db-dump: ## Test the generic database dump helper
	python3 tests/test_db_dump.py

# --- Test environment ---
#
# Test env is just ENV=test with a pre-built configs/test/ tree that is
# regenerated from scratch by scripts/test-env.sh (gitignored).

.PHONY: test-env-create test-env-destroy test-env-status test-bootstrap test-provision test-wireguard-render test-smoke test-reboot test-boot-order test-nut

test-env-create: ## Create test VMs and seed configs/test/
	./scripts/test-env.sh create

test-env-destroy: ## Destroy all test VMs and remove configs/test/
	./scripts/test-env.sh destroy

test-env-status: ## Show test VM status
	./scripts/test-env.sh status

test-bootstrap: ## bootstrap against ENV=test (no password prompt)
	$(MAKE) bootstrap ENV=test BOOTSTRAP_FLAGS=

test-provision: ## provision against ENV=test (no git auto-commit for vault)
	$(MAKE) provision ENV=test WG_KEYS_FLAGS=--no-commit

test-wireguard-render: ## render WG client artifacts for ENV=test
	$(MAKE) wireguard-render ENV=test

test-smoke: ## end-to-end smoke test from the controller via WG (needs sudo)
	@./scripts/test-smoke.sh

test-reboot: ## reboot every test VM and verify services persist across reboots
	@./scripts/test-reboot-check.sh

test-boot-order: ## verify Docker waits for /srv/data and stale binds are caught
	@./scripts/test-boot-order.sh

test-nut: ## test the nut role with the dummy UPS driver (ENV=test)
	@./scripts/test-nut.sh

# --- Validation ---

.PHONY: validate-stacks

validate-stacks: ## Validate stack image digests/tags (REGISTRY=1 to query registries)
	@scripts/validate-stacks.py --env "$(ENV)" $(if $(filter 1 yes true,$(REGISTRY)),--check-registry,)

# --- Setup ---

.PHONY: setup init-config lint

setup: ## Install Ansible, ansible-lint, and required collections
	@./scripts/setup.sh

init-config: ## Create configs/$(ENV)/ from configs/example/ (own git repo)
	@./scripts/init-config.sh "$(ENV)"

lint: ## Run ansible-lint over the repository
	@# Linting needs no vault secrets; a missing vault password file makes
	@# ansible-lint's internal --syntax-check calls fail hard, so drop it.
	@env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-lint

# --- Help ---

.PHONY: help

help: ## Show available targets
	@grep -E '^[a-zA-Z_-]+:.*##' Makefile | awk -F ':.*## ' '{printf "  %-22s %s\n", $$1, $$2}'

.DEFAULT_GOAL := help

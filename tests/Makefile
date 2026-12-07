# Test-only targets, included by the top-level Makefile so that `make test-*`
# keeps working from the repository root. Provisioning targets stay in the
# root Makefile; this file must not be invoked on its own (relative paths such
# as tests/ and scripts/ assume the repository root as the working directory).
ifeq ($(HSP_TOP_MAKEFILE),)
$(error tests/Makefile is included by the top-level Makefile; run make test-* from the repository root)
endif

# --- Local tests (no VMs, no Docker) ---

.PHONY: test-local test-makefile test-compose-deploy test-vault-rekey test-borgmatic test-borg-repo test-ssh-config test-gatus test-caddy test-dnsmasq test-disk-check test-boot-check test-olivetin-agent test-image-updates test-needrestart-notify test-notify-failure test-notifications test-base-sysctls

test-local: test-makefile test-compose-deploy test-vault-rekey test-borgmatic test-borg-repo test-ssh-config test-gatus test-caddy test-dnsmasq test-disk-check test-boot-check test-docker-health test-docker-prune test-image-updates test-nut-notify test-login-notify test-gatus-heartbeat test-update-report test-auto-updates test-reboot-notify test-needrestart-notify test-notify-failure test-notifications test-base-sysctls test-host-ops test-olivetin-agent test-db-dump ## Run fast local tests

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

test-base-sysctls: ## Test the base sysctl merge and template
	env -u ANSIBLE_VAULT_PASSWORD_FILE ansible-playbook -i tests/inventory.yml tests/base_sysctls.yml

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

# README_LLM

This file is optimized for LLM/code-agent navigation.

## Objective

This repository provides a sanitized Ansible framework for HPC cluster setup and operations.
It intentionally excludes real usernames, internal IPs, and plaintext secrets.

## Read Order

1. `README.md`
2. `docs/00_start_here/README.md`
3. `docs/01_setup/02_required_environment_values.md`
4. target playbook directory under `playbooks/`
5. related script directory under `scripts/`

## Core Constraints

- Never commit real usernames, internal IPs, or credentials.
- Keep secrets in `group_vars/secrets.yml` (gitignored), preferably Vault-encrypted.
- Treat `playbooks/90_exceptional_recovery` and `scripts/90_exceptional_recovery` as template-only in public Git.

## Variable Entry Points

- Cluster identity/network: `group_vars/cluster.yml`
- Secrets placeholders: `group_vars/secrets.example.yml`
- Inventory: `inventory/hosts.ini`
- Service-specific config: `group_vars/slurm.yml`, `group_vars/storage.yml`, `group_vars/applications.yml`

## Execution Sequence

1. `playbooks/01_user_access_and_bootstrap`
2. `playbooks/02_slurm_cluster_setup`
3. `playbooks/03_module_system_setup`
4. `playbooks/04_home_directory_sharing`
5. `playbooks/05_storage_and_applications`
6. `playbooks/06_identity_and_access_consistency`
7. `playbooks/07_platform_utilities`

## Authoring Guidance for LLMs

- Prefer minimal, scoped edits.
- Keep filenames in `NN_action_description` style.
- Add docs links when introducing new workflows.
- If adding recovery logic, provide generic templates and avoid environment identifiers.

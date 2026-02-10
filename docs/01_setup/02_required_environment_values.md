# Required Environment Values

This repository is sanitized. Before real use, fill environment-specific values.

## Required user/account values

- `cluster_admin_user`: remote admin account used by Ansible
- `cluster_primary_user`: representative non-root user for validation tasks

## Required network/node values

- controller hostname and private IP
- compute node hostnames and private IPs
- private network CIDR used for NFS and internal services

## Required storage and service values

- object storage endpoint and bucket
- object storage access key and secret key
- Slurm DB password

## Files to update

- `inventory/hosts.ini`
- `group_vars/cluster.yml`
- `group_vars/storage.yml`
- `group_vars/applications.yml`
- `group_vars/slurm.yml`
- `group_vars/secrets.yml`

## Security notes

- Do not commit `group_vars/secrets.yml`
- Encrypt secrets with Ansible Vault

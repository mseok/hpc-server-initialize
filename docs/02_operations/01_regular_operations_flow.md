# Regular Operations Flow

## Typical maintenance cycle

1. Update inventory and vars for target nodes.
2. Run specific playbook with `--limit` on a canary node.
3. Validate service health.
4. Roll out to full target group.
5. Re-run verification playbooks.

## Suggested verification

```bash
ansible-playbook playbooks/02_slurm_cluster_setup/03_verify_slurm_cluster_health.yml
ansible-playbook playbooks/03_module_system_setup/06_verify_module_system_on_all_nodes.yml
ansible-playbook playbooks/06_identity_and_access_consistency/03_verify_uid_gid_consistency_against_master.yml
```

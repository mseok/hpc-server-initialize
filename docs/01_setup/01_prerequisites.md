# Prerequisites

- Linux control node with Ansible installed
- SSH access from control node to all cluster nodes
- `sudo` capability on managed nodes
- Configured inventory file at `inventory/hosts.ini`
- Configured secrets file at `group_vars/secrets.yml`

## Validation commands

```bash
ansible --version
ansible all -m ping
```

# Public Repo Security Checklist

- [ ] No personal usernames in committed files
- [ ] No internal IP addresses in committed files
- [ ] No plaintext passwords, tokens, or keys
- [ ] No private SSH keys or certs
- [ ] `group_vars/secrets.yml` is gitignored
- [ ] Secrets are stored in Vault-encrypted files
- [ ] Inventory contains only placeholders until deployment

## Quick scan examples

```bash
rg -n "(password|secret|token|api[_-]?key|access[_-]?key)" .
rg -n "([0-9]{1,3}\.){3}[0-9]{1,3}" .
rg -n "(icl_|kaist-|@)" .
```

# Run an Ansible playbook

<!-- sources: action.yml, scripts/deploy-ansible.sh, scripts/vault-read.sh -->

Run an Ansible playbook from a workflow, with secrets that never reach a log or a command line,
and prove it converged. At the end a push runs the playbook for real, a pull request runs it in
check mode, and every real run is followed by a second check-mode run that has to find nothing
left to change.

## The workflow

From [`examples/ansible.yml`](https://github.com/MagmaMoose/tremvok/blob/main/examples/ansible.yml):

```yaml
on:
  push:
    branches: [main]
    paths: ['ansible/**']
  pull_request:
    paths: ['ansible/**']
  workflow_dispatch:

permissions:
  contents: read
  pull-requests: write     # the sticky run comment

concurrency:
  group: ansible-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  ansible:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7.0.1
      - uses: MagmaMoose/tremvok@v2
        with:
          target: ansible
          ansible-playbook: ansible/site.yml
          ansible-inventory: ansible/inventory/production
          ansible-galaxy-requirements: ansible/requirements.yml
          ansible-check: auto
          ansible-ssh-private-key: ${{ secrets.ANSIBLE_SSH_KEY }}
          ansible-vault-password: ${{ secrets.ANSIBLE_VAULT_PASSWORD }}
          ansible-ssh-known-hosts: ${{ secrets.ANSIBLE_KNOWN_HOSTS }}
          ansible-verify-idempotence: true
```

`ansible-check: auto` runs check mode on a pull request and a real run everywhere else.
`ansible-verify-idempotence` runs the playbook again in check mode after a successful real run,
and fails if anything would still change. The run's `changed-tasks` and `idempotent` outputs
carry the result.

Runner-agnostic on purpose. A fleet reachable only from inside a private network needs a
self-hosted runner that sits in it. That's your `runs-on:`, and the action does not check,
because the same playbook against reachable hosts is a legitimate use.

## Secrets for the ansible target

The SSH key and the vault password arrive as repository or organisation secrets, passed as
inputs. Tremvok masks each on receipt, writes them to `0600` files under `$RUNNER_TEMP`, and
removes them with a trap that fires however the step exits, nothing reaches a command line,
where `ps` would show it.

```yaml
with:
  target: ansible
  ansible-playbook: ansible/site.yml
  ansible-inventory: ansible/inventory/production
  ansible-ssh-private-key: ${{ secrets.ANSIBLE_SSH_KEY }}
  ansible-vault-password: ${{ secrets.ANSIBLE_VAULT_PASSWORD }}
  ansible-ssh-known-hosts: ${{ secrets.ANSIBLE_KNOWN_HOSTS }}
```

`ansible-ssh-known-hosts` is optional and omitting it disables host-key checking, which the
run says out loud. Supply it for anything reachable from a network you do not control.

### Reading them from HashiCorp Vault instead

If a secret already lives in Vault, name it by reference rather than copying it into a GitHub
secret. A copy is a second thing to rotate, and the failure mode is silent: you rotate in
Vault, the copy keeps working, and nobody finds out until it doesn't.

```yaml
with:
  target: ansible
  ansible-playbook: ansible/site.yml
  ansible-inventory: ansible/inventory/production
  vault-addr: https://vault.example.com:8200
  vault-token: ${{ secrets.VAULT_TOKEN }}
  ansible-ssh-private-key-vault: secret/data/team/app#ssh_private_key
```

The reference is `<path>#<field>`. Each `-vault` input is the **alternative** to the literal
one, never a supplement: setting `ansible-ssh-private-key` and `ansible-ssh-private-key-vault`
together fails rather than quietly preferring one. `ansible-ssh-known-hosts-vault` and
`ansible-vault-password-vault` work the same way.

!!! note "Two different products called Vault"
    `vault-addr` and `vault-token` are HashiCorp Vault. `ansible-vault-password` is
    ansible-vault, the file-encryption tool, and has nothing to do with it. That's why the
    HashiCorp inputs aren't prefixed `ansible-vault-`: it would read as the wrong one.

KV v1 and v2 both work without you saying which: v2 nests the payload one level deeper, and
both shapes are tried. If you're on v2 the path needs its `/data/` segment
(`secret/data/team/app`, not `secret/team/app`), and a 404 says so.

The token needs read on the paths you reference and nothing else. What comes back is masked
and written to a `0600` file exactly like a literal secret, on the same single code path, and
a failed read fails the run rather than continuing with no key.

## Let the playbook read its own Vault secrets

`vault-addr` and `vault-token` let the action resolve `ansible-*-vault` references. They live
in the step's environment, and by default the action removes them before `ansible-playbook`
starts: a token scoped to the fields Tremvok reads would otherwise be usable by every task,
role and collection in the play, and nobody chose that.

`ansible-vault-passthrough: true` chooses it. `VAULT_ADDR`, `VAULT_TOKEN` and
`VAULT_NAMESPACE` are then passed to the playbook, so it can read its own secrets from the
same Vault instead of having them copied into a second store that quietly stops being
rotated. The token is masked. Without both `vault-addr` and `vault-token` set, nothing is
passed and the run says so. Nothing to do with ansible-vault the file-encryption tool; that is
`ansible-vault-password`.

## If something goes wrong

See [Troubleshoot the ansible target](../troubleshooting/ansible.md).

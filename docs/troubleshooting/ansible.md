# Troubleshoot the ansible target

<!-- sources: scripts/deploy-ansible.sh, scripts/vault-read.sh -->

Errors from `target: ansible`, quoted as the run prints them. The setup they refer to is in
[Run an Ansible playbook](../guides/ansible.md), and errors any target can hit are on the main
[Troubleshooting](../troubleshooting.md) page.

## `Vault has nothing at '<path>' (404)`

On a KV v2 mount the read path carries a `/data/` segment that the UI path does not:
`secret/data/team/app`, not `secret/team/app`. That is the cause almost every time.

## `Vault refused the token for '<path>' (403)`

The token is valid and its policy doesn't grant read on that path. It needs read on the
paths you reference and nothing else.

## `Vault has '<path>' but no field '<field>' in it. Fields present: ...`

The reference is `<path>#<field>` and the field half doesn't exist. The message lists the
field names that do, never their values.

## `cannot reach Vault at <addr> (no response)`

From a private network this usually means the runner isn't on it. Check `runs-on` before
checking the address.

## `ansible-ssh-private-key and ansible-ssh-private-key-vault are both set`

Pick one. A literal secret and a Vault reference to the same thing is a mistake worth failing
on, rather than one silently winning.

## `the playbook is not idempotent: a second check-mode run still wants to change <n> task(s) on <hosts>`

The playbook applied cleanly and then, run again in check mode, still reported changes. That
means it doesn't converge. A zero exit only proves it ran.

Usual causes: a `command`/`shell` task with no `creates`/`changed_when`, or a template that
renders differently every run (a timestamp, an unsorted dict). Fix the task, or set
`ansible-verify-idempotence: false` if you accept the gap.

## `the playbook applied cleanly but could not be re-run in check mode`

A task with no check-mode support. Give it `check_mode: false`, or turn the verification off. The
fix is in the playbook, not in the deploy.

## `no playbook at <path>` / `no galaxy requirements file at <path>`

Paths are relative to `working-directory`. Both are checked before anything is installed.

## The playbook cannot see `VAULT_ADDR` or `VAULT_TOKEN`

By design. The action removes them from the environment before `ansible-playbook` starts, so a
token scoped to the fields Tremvok reads is not handed to every task, role and collection in
the play. Set `ansible-vault-passthrough: true` to pass them through deliberately. With
passthrough on and either `vault-addr` or `vault-token` missing, the run warns and passes
neither: half a credential fails inside a task, a long way from the cause.

## The playbook cannot see `SSH_PRIVATE_KEY` or `VAULT_PASSWORD` either

Also by design, and with no way to turn it off. Both are unset once their values are on disk
in `0600` files, which is what `--private-key` and `--vault-password-file` point at. A play
that wants the key or the vault password should take the file it is already given rather than
read the environment, and unlike a Vault token there is nothing a playbook can do with these
that the file does not already serve.

## `host-key checking is off for this run`

A warning, not an error. You didn't supply `ansible-ssh-known-hosts`. It's a real downgrade, so
it's said out loud rather than defaulted quietly. Supply the entries for anything reachable from
a network you don't control.

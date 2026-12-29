#!/usr/bin/env bats

load helper

setup() {
  setup_common
  cd "$WORK"
  mkdir -p terraform/aws/prod/eu-west-1/api terraform/aws/prod/eu-west-1/artifacts \
           terraform/aws/modules/tremvok-api terraform/oci/prod/network
  touch terraform/terragrunt.hcl terraform/root.hcl
  touch terraform/aws/prod/eu-west-1/api/terragrunt.hcl
  touch terraform/aws/prod/eu-west-1/artifacts/terragrunt.hcl
  touch terraform/aws/modules/tremvok-api/terragrunt.hcl
  touch terraform/oci/prod/network/terragrunt.hcl
}

@test "all finds every leaf and never the shared root" {
  run bash "${SCRIPTS}/terragrunt-discover.sh" all
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
  [[ "$output" == *"terraform/oci/prod/network"* ]]
  # `terraform/` itself holds the shared include, not a stack.
  refute grep -qx "terraform" <<<"$output"
}

@test "modules are excluded: a module has no state of its own" {
  run bash "${SCRIPTS}/terragrunt-discover.sh" all
  [[ "$output" != *"modules/tremvok-api"* ]]
}

@test "a changed file maps to its enclosing stack" {
  printf 'terraform/aws/prod/eu-west-1/api/terragrunt.hcl\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$output" = "terraform/aws/prod/eu-west-1/api" ]
}

@test "a file nested inside a stack still finds it" {
  mkdir -p terraform/aws/prod/eu-west-1/api/files/deep
  printf 'terraform/aws/prod/eu-west-1/api/files/deep/policy.json\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$output" = "terraform/aws/prod/eu-west-1/api" ]
}

@test "a shared root.hcl above several stacks maps to all of them, instead of the zero stacks that published a false green check" {
  # The failure: a change to shared configuration walked UP looking for an enclosing stack,
  # found none, and mapped to nothing. The run then published "No Terraform stacks affected"
  # as SUCCESS and the pull request merged green with every stack under that root unplanned.
  # Every stack beneath it includes it through find_in_parent_folders, so every one changed.
  printf 'terraform/aws/root.hcl\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/artifacts"* ]]
  # Beneath a different root, so untouched by this change.
  refute grep -qx "terraform/oci/prod/network" <<<"$output"
}

@test "a shared file at ROOT_DIR itself maps to every stack, because a file every stack includes has changed every stack" {
  printf 'terraform/root.hcl\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/artifacts"* ]]
  [[ "$output" == *"terraform/oci/prod/network"* ]]
}

@test "exclusions still apply to the expanded set, so a shared root never drags a module in as a stack" {
  mkdir -p terraform/aws/shared-lib/base
  touch terraform/aws/shared-lib/base/terragrunt.hcl
  printf 'terraform/root.hcl\n' >changed.txt
  EXCLUDE_SEGMENTS='modules shared-lib' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
  refute grep -q 'modules/tremvok-api' <<<"$output"
  refute grep -q 'shared-lib' <<<"$output"
}

@test "a deleted shared file still maps to the stacks beneath it, because its directory may no longer exist to test for" {
  # No mkdir and no touch: the path is a deletion, so nothing on disk answers for it.
  printf 'terraform/aws/gone-root.hcl\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/artifacts"* ]]
}

@test "a changed module maps to the stacks in its subtree, because mapping it to nothing publishes a green check saying no stack was affected" {
  # THIS REVERSES AN EARLIER DECISION, deliberately. The previous rule was that a module maps
  # to nothing, on the argument that guessing which stacks use it from its path is how a module
  # tidy-up plans the whole estate, and that the drift run covers what is missed.
  #
  # What changed is knowing what the narrow answer actually does. Zero stacks is not reported
  # as "we did not look"; deploy-terragrunt.sh publishes SUCCESS with "No Terraform stacks
  # affected", the pull request merges green, and the merge applies nothing. A real change to
  # shared logic lands with nothing planned and nobody told, until the drift run notices, if it
  # is not already red.
  #
  # The two errors are not symmetric. Planning is read only, and an apply only applies what its
  # plan found, so a module edit that changes no stack produces an empty diff and applies
  # nothing anyway: the wide answer costs wall-clock. The narrow one costs correctness. Which
  # stacks a module reaches cannot be known without evaluating the HCL, so the choice is
  # between two guesses, and this is the one that fails loudly.
  printf 'terraform/aws/modules/tremvok-api/main.tf\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
  # Still bounded: it answers at the first ancestor that holds stacks and never widens to the
  # whole root, so an unrelated estate under the same root is untouched.
  refute grep -q 'terraform/oci' <<<"$output"
}

@test "an unrelated changed file maps to nothing" {
  printf 'README.md\n.github/workflows/ci.yaml\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ -z "$output" ]
}

@test "a changed path outside ROOT_DIR maps to nothing even though it has no enclosing stack, because the walk-down is for shared Terraform configuration and not for every file in the repository" {
  # The shape that would break this: expanding "no enclosing stack" without checking the path
  # is inside ROOT_DIR at all, which turns a README edit into a plan of the whole estate.
  printf 'docs/setup.md\nscripts/lib/common.sh\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "several files in one stack yield it once" {
  printf 'terraform/aws/prod/eu-west-1/api/terragrunt.hcl\nterraform/aws/prod/eu-west-1/api/x.tf\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$(wc -l <<<"$output")" -eq 1 ]
}

@test "a deleted file's stack is still found" {
  printf 'terraform/oci/prod/network/gone.tf\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$output" = "terraform/oci/prod/network" ]
}

@test "a shared file does not reach a SIBLING directory whose name it merely prefixes, because the trailing slash is what stops terraform/eu matching terraform/eurofiber" {
  mkdir -p terraform/eu/live terraform/eurofiber/live
  touch terraform/eu/live/terragrunt.hcl
  touch terraform/eurofiber/live/terragrunt.hcl
  touch terraform/eu/root.hcl
  printf 'terraform/eu/root.hcl\n' >changed.txt
  run env ROOT_DIR=terraform bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/eu/live"* ]]
  refute grep -q 'eurofiber' <<<"$output"
}

@test "a shared file above the stacks reaches them by walking up its ancestors, because a module lives in an excluded directory that no stack sits beneath" {
  mkdir -p terraform/estate/_modules/thing terraform/estate/prod
  touch terraform/estate/prod/terragrunt.hcl
  touch terraform/estate/_modules/thing/main.tf
  printf 'terraform/estate/_modules/thing/main.tf\n' >changed.txt
  run env ROOT_DIR=terraform EXCLUDE_SEGMENTS="_modules" bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  # One level of dirname finds nothing here: no stack sits under _modules/thing. Zero stacks
  # would be published as "No Terraform stacks affected" on a green check.
  [[ "$output" == *"terraform/estate/prod"* ]]
}

# ── a stack excluded by name owns its subtree ────────────────────────────────────────────
# What this prevents was found on a live estate: an edit to a hand-applied firewall stack walked
# past it, found no enclosing stack, was taken for shared configuration, and widened to the k3s
# cluster beside it. The plan showed the cluster's VMs being resized back to what the base branch
# said, and an approval would have applied that.

firewall_beside_stacks() {
  mkdir -p terraform/aws/prod/eu-west-1/firewall
  touch terraform/aws/prod/eu-west-1/firewall/terragrunt.hcl
}

@test "a change inside a stack excluded by name maps to nothing, not to the stacks beside it" {
  firewall_beside_stacks
  printf 'terraform/aws/prod/eu-west-1/firewall/rules.tf\n' >changed.txt
  EXCLUDE_SEGMENTS='modules firewall' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a file deep inside an excluded stack is owned by it too" {
  firewall_beside_stacks
  mkdir -p terraform/aws/prod/eu-west-1/firewall/rules/inbound
  printf 'terraform/aws/prod/eu-west-1/firewall/rules/inbound/web.json\n' >changed.txt
  EXCLUDE_SEGMENTS='modules firewall' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "deleting an excluded stack maps to nothing, though its terragrunt.hcl is no longer there to find" {
  printf '%s\n' 'terraform/aws/prod/eu-west-1/firewall/terragrunt.hcl' \
    'terraform/aws/prod/eu-west-1/firewall/main.tf' >changed.txt
  EXCLUDE_SEGMENTS='modules firewall' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an excluded stack owns only itself: a change to a stack beside it still plans that stack" {
  firewall_beside_stacks
  printf '%s\n' 'terraform/aws/prod/eu-west-1/firewall/rules.tf' \
    'terraform/aws/prod/eu-west-1/api/main.tf' >changed.txt
  EXCLUDE_SEGMENTS='modules firewall' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [ "$output" = "terraform/aws/prod/eu-west-1/api" ]
}

@test "a directory excluded only because it sits under an excluded one is shared code, and still widens" {
  # modules/tremvok-api holds a terragrunt.hcl in this fixture, but `tremvok-api` is not in the
  # exclude list: `modules` is. That is a module, and a module edit plans what it may reach.
  printf 'terraform/aws/modules/tremvok-api/main.tf\n' >changed.txt
  EXCLUDE_SEGMENTS='modules firewall' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
}

@test "an exclude entry with a slash owns its whole tree, however many stacks it holds" {
  printf 'terraform/aws/prod/eu-west-1/api/main.tf\n' >changed.txt
  EXCLUDE_SEGMENTS='modules terraform/aws' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an exclude entry with a slash keeps its stacks out of all, and only those" {
  EXCLUDE_SEGMENTS='modules terraform/aws' run bash "${SCRIPTS}/terragrunt-discover.sh" all
  [ "$status" -eq 0 ]
  [ "$output" = "terraform/oci/prod/network" ]
}

@test "an exclude entry with a slash can name one stack that shares its name with others" {
  mkdir -p terraform/oci/dev/network
  touch terraform/oci/dev/network/terragrunt.hcl
  printf 'terraform/oci/dev/network/main.tf\n' >changed.txt
  EXCLUDE_SEGMENTS='modules dev/network' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  EXCLUDE_SEGMENTS='modules dev/network' run bash "${SCRIPTS}/terragrunt-discover.sh" all
  [[ "$output" == *"terraform/oci/prod/network"* ]]
  [[ "$output" != *"terraform/oci/dev/network"* ]]
}

@test "an exclude entry with a slash does not reach a sibling whose name it merely prefixes" {
  mkdir -p terraform/awsome/prod
  touch terraform/awsome/prod/terragrunt.hcl
  EXCLUDE_SEGMENTS='modules terraform/aws' run bash "${SCRIPTS}/terragrunt-discover.sh" all
  [[ "$output" == *"terraform/awsome/prod"* ]]
}

@test "direct maps a change to the stack it sits inside" {
  printf 'terraform/aws/prod/eu-west-1/api/nested/main.tf\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" direct changed.txt
  [ "$status" -eq 0 ]
  [ "$output" = "terraform/aws/prod/eu-west-1/api" ]
}

@test "direct maps a shared file and a module to no stack and warns on stderr, where changed widens" {
  printf 'terraform/root.hcl\nterraform/aws/modules/tremvok-api/main.tf\n' >changed.txt
  stacks="$(bash "${SCRIPTS}/terragrunt-discover.sh" direct changed.txt 2>warned.txt)"
  [ -z "$stacks" ]
  grep -q 'terraform/root.hcl belongs to no single stack' warned.txt
  grep -q 'terraform/aws/modules/tremvok-api/main.tf belongs to no single stack' warned.txt
}

@test "direct keeps the stacks a change sits inside beside a shared file it does not widen" {
  printf 'terraform/root.hcl\nterraform/oci/prod/network/main.tf\n' >changed.txt
  stacks="$(bash "${SCRIPTS}/terragrunt-discover.sh" direct changed.txt 2>/dev/null)"
  [ "$stacks" = "terraform/oci/prod/network" ]
}

@test "direct ignores documentation, inside a stack and out, without a warning" {
  printf 'terraform/README.md\nterraform/oci/prod/network/README.md\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" direct changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "direct maps a change inside an excluded stack to nothing, without a warning" {
  firewall_beside_stacks
  printf 'terraform/aws/prod/eu-west-1/firewall/rules.tf\n' >changed.txt
  EXCLUDE_SEGMENTS='modules firewall' run bash "${SCRIPTS}/terragrunt-discover.sh" direct changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "direct ignores a path outside the root, a stack there included" {
  mkdir -p other/stack
  touch other/stack/terragrunt.hcl
  printf 'README.md\ndocs/setup.txt\nother/stack/main.tf\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" direct changed.txt
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an exclude entry means the same with a trailing slash or a leading ./" {
  mkdir -p terraform/aws/prod/x terraform/gcp/prod/y
  touch terraform/aws/prod/x/terragrunt.hcl terraform/gcp/prod/y/terragrunt.hcl
  EXCLUDE_SEGMENTS='modules terraform/aws/ ./terraform/gcp' run bash "${SCRIPTS}/terragrunt-discover.sh" all
  [ "$status" -eq 0 ]
  [[ "$output" != *"terraform/aws/prod/x"* ]]
  [[ "$output" != *"terraform/gcp/prod/y"* ]]
}

# ── a shared file stops at the stacks it belongs to, hand-applied ones included ──────────
# What this prevents: a root.hcl whose subtree held only hand-applied stacks found nothing to
# plan beneath it, walked on to ROOT_DIR, and planned every stack in the estate, none of which
# includes it. An approval would have applied whatever was pending in all of them.

@test "a shared file whose stacks are all applied by hand plans nothing, not every stack under the root" {
  touch terraform/oci/root.hcl
  printf 'terraform/oci/root.hcl\n' >changed.txt
  stacks="$(EXCLUDE_SEGMENTS='modules network' bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt 2>warned.txt)"
  [ -z "$stacks" ]
  grep -q 'terraform/oci/root.hcl reaches only stacks applied by hand' warned.txt
}

@test "a run that excludes another environment's directory plans nothing for that environment's shared files" {
  # One run per environment over one estate: the dev run excludes terraform/oci/prod by
  # directory. oci's root.hcl reaches only prod's stacks, so the dev run plans none of aws.
  touch terraform/oci/root.hcl
  printf 'terraform/oci/root.hcl\n' >changed.txt
  EXCLUDE_SEGMENTS='modules terraform/oci/prod' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" != *"terraform/aws/"* ]]
}

@test "a shared file beside both pipeline and hand-applied stacks still plans the pipeline ones" {
  firewall_beside_stacks
  printf 'terraform/aws/root.hcl\n' >changed.txt
  EXCLUDE_SEGMENTS='modules firewall' run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
  [[ "$output" != *"firewall"* ]]
}

@test "a module still widens past a terragrunt.hcl that sits under an excluded segment" {
  # modules/tremvok-api holds a terragrunt.hcl in this fixture. It is shared code, not a stack
  # applied by hand, so it must not stop the widening at its own directory.
  printf 'terraform/aws/modules/tremvok-api/main.tf\n' >changed.txt
  run bash "${SCRIPTS}/terragrunt-discover.sh" changed changed.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"terraform/aws/prod/eu-west-1/api"* ]]
}

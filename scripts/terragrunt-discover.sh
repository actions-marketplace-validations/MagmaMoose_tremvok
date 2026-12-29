#!/usr/bin/env bash
# Map a set of changed files to the Terragrunt stacks they affect.
#
# A "stack" is a directory containing `terragrunt.hcl` that is not the repository's root
# configuration and not a shared module. Three modes:
#
#   all             every stack under ROOT_DIR (the scheduled drift run, and manual full runs)
#   changed <file>  only the stacks that own a changed path
#   direct <file>   the same without the widening below: a path no stack owns maps to nothing,
#                   and neither does a path outside ROOT_DIR
#
# Changed-file mapping walks *up* from each changed path to the nearest enclosing stack, so
# editing a file three directories inside a stack still finds it.
#
# A path with NO enclosing stack is the other half of the map, and it used to be answered with
# silence. A shared `root.hcl` sits ABOVE every stack that includes it through
# find_in_parent_folders, so walking up from it finds nothing, and a change to it reported
# zero stacks and published the check as "No Terraform stacks affected" while every stack under
# it had in fact changed. So the walk goes the other way too: a changed path inside ROOT_DIR
# with no enclosing stack maps to every stack BENEATH its own directory. `terraform/azure/
# root.hcl` is every stack under `terraform/azure`, and a path directly in ROOT_DIR
# (`terraform/root.hcl`) is legitimately every stack there is, because that is what including
# it from everywhere means.
#
# A change under `modules/` widens the same way, to the stacks beneath the nearest ancestor that
# has any (see the long note in changed_stacks for why the wide answer is the safe one). A change
# inside a stack excluded by name does not: that stack is applied by hand and owns its subtree,
# so the change maps to nothing. An exclude entry holding a `/` names a directory outright, and
# everything under it is applied by hand the same way, however many stacks it holds.
set -euo pipefail
# shellcheck source=scripts/lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"

ROOT_DIR="${ROOT_DIR:-terraform}"
# Directory names that hold shared code rather than a stack. Matched as a whole path segment.
EXCLUDE_SEGMENTS="${EXCLUDE_SEGMENTS:-modules _modules .terragrunt-cache .terraform}"
# `terraform/aws/` and `./terraform/aws` would otherwise exclude nothing, without a word.
normalised=""
for segment in $EXCLUDE_SEGMENTS; do
  segment="${segment#./}"
  normalised="${normalised} ${segment%/}"
done
EXCLUDE_SEGMENTS="$normalised"

mode="${1:-all}"
changed_file="${2:-}"

is_excluded() {
  local path="$1" segment
  for segment in $EXCLUDE_SEGMENTS; do
    case "/${path}/" in
      */"${segment}"/*) return 0 ;;
    esac
  done
  return 1
}

# A stack is a directory with terragrunt.hcl in it. `root.hcl` / `terragrunt.hcl` at the very
# top of ROOT_DIR is the shared include, not a stack, so ROOT_DIR itself never qualifies.
is_stack() {
  local dir="$1"
  [[ "$dir" == "$ROOT_DIR" || "$dir" == "." ]] && return 1
  is_excluded "$dir" && return 1
  [[ -f "${dir}/terragrunt.hcl" ]]
}

# A stack excluded by its own name: `edge-gateway-firewall` in the exclude list, and a
# terragrunt.hcl in a directory of that name. It is applied by hand, and it owns everything inside
# it, so a change there maps to nothing. A directory excluded only because it sits under an
# excluded one (`modules/x`) is not one of these: that is shared code, and it widens below. The
# terragrunt.hcl is looked for in the change list as well, because deleting the stack deletes it.
is_excluded_stack() {
  local dir="$1" segment
  [[ "$dir" == "$ROOT_DIR" || "$dir" == "." ]] && return 1
  for segment in $EXCLUDE_SEGMENTS; do
    if [[ "$segment" == */* ]]; then
      if [[ "/${dir}" == */"${segment}" ]]; then return 0; fi
      continue
    fi
    if [[ "${dir##*/}" == "$segment" ]]; then
      [[ -f "${dir}/terragrunt.hcl" ]] || grep -qxF "${dir}/terragrunt.hcl" "$changed_file"
      return
    fi
  done
  return 1
}

all_stacks() {
  [[ -d "$ROOT_DIR" ]] || return 0
  # `if` rather than `is_stack && printf`: under `set -e` with `pipefail`, a loop whose LAST
  # iteration hits an excluded directory exits non-zero, which fails the whole pipeline. The
  # symptom is discovery working until somebody adds a module that sorts last.
  find "$ROOT_DIR" -name terragrunt.hcl -type f 2>/dev/null \
    | while read -r hcl; do
        dir="$(dirname "$hcl")"
        if is_stack "$dir"; then printf '%s\n' "$dir"; fi
      done \
    | sort -u
}

# Stacks applied by hand: inside a stack excluded by name, or under a directory an exclude entry
# with a `/` names. The pipeline never touches them, but they are still stacks, so they mark the
# subtree a shared file belongs to (see the widening below).
owned_stacks() {
  [[ -d "$ROOT_DIR" ]] || return 0
  find "$ROOT_DIR" -name terragrunt.hcl -type f 2>/dev/null \
    | while read -r hcl; do
        dir="$(dirname "$hcl")"
        if is_stack "$dir"; then continue; fi
        up="$dir"
        while [[ "$up" == "$ROOT_DIR"/* ]]; do
          if is_excluded_stack "$up"; then
            printf '%s\n' "$dir"
            break
          fi
          up="$(dirname "$up")"
        done
      done \
    | sort -u
}

changed_stacks() {
  [[ -n "$changed_file" && -f "$changed_file" ]] || tremvok::fail "discover changed needs a file of changed paths"
  # Every stack, once, outside the loop: the walk-down below asks the same question of the
  # same tree for each changed path, and find is the expensive part. Assigned from a function
  # whose own last command is `sort -u`, so the assignment cannot inherit a false test.
  local every_stack every_owned
  every_stack="$(all_stacks)"
  every_owned="$(owned_stacks)"
  while read -r path; do
    [[ -n "$path" ]] || continue
    # Documentation moves nothing, and a stack outside ROOT_DIR is no stack this run may apply.
    if [[ "$mode" == "direct" ]]; then
      if [[ "$path" == *.md ]]; then continue; fi
      if [[ "$ROOT_DIR" != "." && "$path" != "$ROOT_DIR"/* ]]; then continue; fi
    fi
    dir="$(dirname "$path")"
    found=false
    owned=false
    # Walk up until a stack is found or the tree runs out. A deleted file's directory may no
    # longer exist, which is why this tests for terragrunt.hcl rather than for the directory.
    #
    # A stack excluded by name stops the walk and maps the path to nothing. Without that, a path
    # inside one walks straight past it, finds no enclosing stack, and the branch below takes it
    # for shared configuration and widens it to every stack beside it: an edit to a hand-applied
    # firewall stack planned the k3s cluster next to it, and an approval would have applied that
    # cluster from the pull request's base.
    while [[ "$dir" != "." && "$dir" != "/" ]]; do
      if is_stack "$dir"; then
        printf '%s\n' "$dir"
        found=true
        break
      fi
      if is_excluded_stack "$dir"; then
        owned=true
        break
      fi
      dir="$(dirname "$dir")"
    done
    # No enclosing stack, so the path is shared configuration sitting ABOVE the stacks rather
    # than inside one: a root.hcl every stack includes, or a module several of them source.
    # Walk back up its ancestors while still inside ROOT_DIR, and at each one take every stack
    # beneath it, stopping at the first ancestor that yields any.
    #
    # One level of `dirname` is NOT enough, and the case that proves it is the one this whole
    # branch exists for. A shared module lives in a directory the exclude list keeps out of the
    # stack list, `_modules` say, so no stack is ever beneath it and one level finds nothing.
    # The estate this was measured against maps a module change to three stacks by walking up
    # and to zero by not, and zero is published as "No Terraform stacks affected" on a green
    # check. Reaching a whole subtree from a module edit is not a guess to be refused; which
    # stacks a module reaches cannot be known without evaluating the HCL, and the wide answer
    # is the safe direction because the narrow one silently applies nothing.
    #
    # Stopping at the first ancestor that yields stacks is what keeps it from widening to the
    # entire root every time: `terraform/eurofiber/_modules/x` answers at `terraform/eurofiber`
    # and never asks `terraform`.
    #
    # `$every_stack` is already filtered, so exclusions apply to the expanded set for free. A
    # path directly in ROOT_DIR answers at ROOT_DIR and therefore every stack, which is correct
    # rather than a case to suppress: a file every stack includes has changed every stack.
    #
    # Stacks applied by hand count when deciding where to stop, and are then left out. Without
    # that, a `root.hcl` whose subtree holds only hand-applied stacks walked on past it and
    # planned every stack under ROOT_DIR, none of which includes it.
    if [[ "$found" == false && "$owned" == false && "$path" == "$ROOT_DIR"/* ]]; then
      # `direct` is for a run that applies what it finds with no reviewer beyond the author, and a
      # shared file reaches stacks nobody named, with whatever was pending in them. On stderr,
      # because stdout is the stack list.
      if [[ "$mode" == "direct" ]]; then
        tremvok::warn "${path} belongs to no single stack, so this run plans nothing for it. Its pull request planned the stacks it reaches; apply those by name with terragrunt-stacks." >&2
        continue
      fi
      base="$(dirname "$path")"
      while [[ "$base" == "$ROOT_DIR"/* || "$base" == "$ROOT_DIR" ]]; do
        matched=false
        while IFS= read -r stack; do
          # The trailing slash is load-bearing: without it `terraform/eu` would match
          # `terraform/eurofiber`, and a change in one directory would plan a sibling's stacks.
          if [[ -n "$stack" && "$stack" == "$base"/* ]]; then
            printf '%s\n' "$stack"
            matched=true
          fi
        done <<<"$every_stack"
        if [[ "$matched" == true ]]; then break; fi
        while IFS= read -r stack; do
          if [[ -n "$stack" && "$stack" == "$base"/* ]]; then matched=true; fi
        done <<<"$every_owned"
        if [[ "$matched" == true ]]; then
          tremvok::warn "${path} reaches only stacks applied by hand under ${base}, so this run plans nothing for it." >&2
          break
        fi
        [[ "$base" == */* ]] || break
        base="$(dirname "$base")"
      done
    fi
    # Same pipefail trap as above, and the reason both loops end on an `if` rather than a bare
    # test: a loop whose last iteration ends on a false test returns non-zero, and under
    # `set -e` with `pipefail` that kills discovery for every path after it.
  done <"$changed_file" | sort -u
}

case "$mode" in
  all) all_stacks ;;
  changed|direct) changed_stacks ;;
  *) tremvok::fail "usage: terragrunt-discover.sh all|changed|direct [changed-files-file]" ;;
esac

# protect-against-force-pushes

Mass-apply GitHub rulesets that block force pushes and default-branch deletion across every repository you administer.

If an AI agent, CLI workflow, or bulk script can touch all your repos, one bad command can too. This script adds a server-side safety rail behind that power.

![Threat and protection overview](./assets/threat-protection-simple.png)

## Important limitation

This project uses GitHub repository rulesets.

That means:

- public repositories can use this on GitHub Free
- private repositories need GitHub Pro, Team, or Enterprise for native ruleset protection

If your repository is private and your GitHub plan does not support rulesets, this script cannot force GitHub to protect it server-side.

In that case you have three real options:

1. make the repository public
2. upgrade the GitHub plan
3. add secondary safeguards such as audit mode, local hooks, PR-only workflows, or backup mirroring

## Prompt guardrails are not enough

Telling an AI agent in a markdown file or system prompt:

- "do not force-push"
- "do not touch production"
- "do not delete data"

is useful guidance, but it is not a security boundary.

Why:

- prompts can be misunderstood
- generated commands can still be wrong
- tools can be over-permissioned
- one mistaken command can still hit real infrastructure

That is why this project exists.

If an AI has real GitHub, server, or database access, safety instructions alone are not enough. Use platform guardrails, least-privilege credentials, and recovery paths.

## AI safety for GitHub admins

More teams are letting AI work inside terminals, CI systems, and repository automation. That increases speed, but it also increases the chance of high-impact mistakes being executed at machine speed.

This project is built for that exact risk.

It helps protect your GitHub estate when:

- an AI coding agent runs `gh` with repo admin permissions
- an LLM-generated script is accepted too quickly
- an automation pipeline gets broad GitHub access
- a human operator delegates sensitive admin work to AI-assisted tooling

The core idea is simple: do not rely on the caller to be careful. Put protection on the GitHub side.

## What it protects

The script creates two repository rulesets:

- `Block force pushes on all branches`: `non_fast_forward` on `~ALL`, including nested names such as `feature/x`
- `Block deletion of the default branch`: `deletion` on `~DEFAULT_BRANCH`

Other branches can still be deleted, so cleaning up merged branches keeps working. It works as an idempotent enforcement pass across a user or organization.

That means even if an AI-driven workflow attempts a destructive branch rewrite, GitHub can reject it before damage spreads.

## Why this is useful

The problem is not just humans making mistakes. The problem is high-privilege automation operating at scale:

- shell scripts
- CI jobs
- internal tooling
- rushed admin work with `gh`
- AI agents using a terminal and a GitHub token

This project does not "detect AI" or "block AI." It does something more useful: it limits what AI-assisted admin workflows can break by enforcing branch safety at the platform layer.

## Quick start

### Requirements

- `gh` installed
- authenticated via `gh auth login`
- admin rights on the target repositories

### Run

```bash
chmod +x protect-repos.sh
./protect-repos.sh my-org
```

Dry run first if you want to inspect behavior:

```bash
./protect-repos.sh --dry-run my-org
./protect-repos.sh --update --dry-run my-org
./protect-repos.sh --audit my-org
./protect-repos.sh --audit --format csv my-org
```

## What the script does

1. Lists up to 1000 non-archived repositories for the given user or org
2. Filters to repos where your GitHub account can administer settings
3. Checks whether each of the two rulesets already exists
4. Creates the missing ones
5. Reports a ruleset as outdated when it is disabled, weakened or does not match the current policy; `--update` replaces it, including any rules added to it by hand

That makes repeated runs safe and useful for audits.

Audit mode reports which repositories are:

- `protected`
- `outdated`
- `missing`
- `blocked_by_plan`
- `error`

A repository counts as `protected` only when both rulesets are in place. The detail column shows their ids as `deletion/force-push`.

## Example output

```text
Repo: acme/api
  Block deletion of the default branch
  OK: ruleset already exists: 123456
  Block force pushes on all branches
  OK: ruleset already exists: 123457
```

## Why server-side rules matter

Local discipline is not enough when automation has broad permission.

You can trust developers.
You can review prompts.
You can still lose branch history with one bad AI-generated action.

Rulesets are valuable because GitHub enforces them even when the caller is a CLI, a script, or an automated agent.

That is the key AI protection property here:

- the model can be wrong
- the script can be unsafe
- the token can still be real
- GitHub policy remains the final control

## Scope and limits

This is a guardrail, not a full security program.

It helps against:

- accidental force pushes
- destructive admin scripts
- unsafe automation defaults
- overpowered AI-assisted workflows
- AI agents acting with excessive repository permissions

It does not replace:

- least-privilege tokens
- sandboxing for AI agents
- required reviews
- status checks
- audit logging
- repository ownership controls

It also does not bypass GitHub plan limits for private repositories.

It also does not assume that AI instructions are reliable protection. A markdown policy or system prompt can reduce mistakes, but it cannot replace server-side enforcement.

It also does not stop someone with write access from deleting a branch other than the default one, or from deleting it and pushing a rewritten version under the same name.

It also does not stop a token with admin rights from editing or deleting the ruleset itself. The rule stops a stray `git push --force`. To stop a determined or confused agent, give it a token without admin rights and run this script with a separate one.

## Upgrading from the May 2026 version

The first version targeted `refs/heads/*`. In GitHub's patterns `*` does not match `/`, so branches such as `feature/x` were not protected. It also blocked deletion of every branch it matched, which got in the way of cleaning up merged branches. Run `./protect-repos.sh --audit <owner>` to find affected repositories and `./protect-repos.sh --update <owner>` to fix them.

## Files

- [protect-repos.sh](./protect-repos.sh): CLI script
- [ARTICLE.md](./ARTICLE.md): short explainer article

## Next improvements

- JSON output for audit mode
- org-wide policy bundles beyond force-push protection

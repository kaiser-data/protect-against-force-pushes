<div align="center">

# protect-against-force-pushes

### One bad command shouldn't be able to rewrite every repo you own.

**A small script that turns on GitHub rulesets across all your repositories:**
**force pushes blocked on every branch, deletion blocked on the default branch.**

<img src="./assets/drinking-bird-enter.jpg" width="49%" alt="Generated image. A drinking bird toy keeps pecking the Enter key. The monitor behind it shows Allow? y six times, then git push --force.">
<img src="./assets/poster-git-push-force.jpg" width="49%" alt="Poster. Top: One command, git push --force. Bottom: GitHub says no, followed by the ruleset: Block force pushes on all branches, rule non_fast_forward, branches ~ALL, bypass actors none.">

*Someone, or something, will press Enter once too often.*

</div>

An AI agent, a CI job or a tired human with an admin token can run `git push --force` on any of your repos. "Never force-push" in a prompt or `CLAUDE.md` is advice. A ruleset is enforced by GitHub, whoever is calling.

> **Private repositories** need GitHub Pro, Team or Enterprise. On GitHub Free, rulesets protect public repositories only.

## Quick start

You need [`gh`](https://cli.github.com/) (logged in with `gh auth login`), [`jq`](https://jqlang.org/) and admin rights on the repositories.

```bash
git clone https://github.com/kaiser-data/protect-against-force-pushes.git
cd protect-against-force-pushes

# 1. See what is protected today. Read-only.
./protect-repos.sh --audit <your-user-or-org>

# 2. Preview what would be created. Changes nothing.
./protect-repos.sh --dry-run <your-user-or-org>

# 3. Create the missing rulesets.
./protect-repos.sh <your-user-or-org>
```

The audit prints one line per repository:

```text
REPOSITORY                                              STATUS             DETAIL
acme/api                                                protected          123456/123457
acme/website                                            missing            -/-
acme/internal                                           blocked_by_plan    -
```

New repositories are not covered automatically. Run the script again after creating some; repositories that are already protected are left alone.

## What it creates

| Ruleset | Rule | Applies to |
|---|---|---|
| `Block force pushes on all branches` | `non_fast_forward` | `~ALL`, including nested names such as `feature/x` |
| `Block deletion of the default branch` | `deletion` | `~DEFAULT_BRANCH` |

Neither ruleset has bypass actors, so the rules apply to admins too. Other branches can still be deleted, so cleaning up merged branches keeps working.

The script covers up to 1000 non-archived repositories per run, and only those your account can administer.

## Options

| Option | What it does |
|---|---|
| `--audit` | Reports the status of every repository. Read-only. |
| `--audit --format csv` | The same report as CSV. |
| `--dry-run` | Shows what would be written, without writing it. Combine with `--update` to preview repairs. |
| `--exclude <pattern>` | Allows force pushes on matching branches. Repeatable, see below. |
| `--update` | Also replaces outdated rulesets. Any rules you added to them by hand are lost. |

| Audit status | Meaning | Fix |
|---|---|---|
| `protected` | Both rulesets are in place | None needed |
| `missing` | Neither ruleset exists | Run the script |
| `outdated` | Only one ruleset is in place, or one was disabled or changed | Run with `--update` |
| `blocked_by_plan` | Private repository on a plan without rulesets | Upgrade the plan or make the repository public |
| `error` | GitHub could not be read | Check the message and your access |

The detail column shows the ruleset ids as `deletion/force-push`.

### Allow force pushes on feature branches

By default, force pushes are blocked on every branch, so a rebased feature branch cannot be pushed again. If your team rebases, exclude those branches:

```bash
./protect-repos.sh --exclude 'feature/**/*' --exclude 'fix/**/*' <your-user-or-org>
```

- **Quote the pattern.** `feature/*` matches `feature/x` only; `feature/**/*` also matches `feature/x/y`.
- **Use the same patterns every time.** The script does not store them. Without them, `--audit` reports these repositories as `outdated` and `--update` removes the exclusions.
- **Already protected repositories** need `--update` as well to pick up a new exclusion.
- **Keep patterns narrow.** A pattern that matches your default branch would allow force pushes there. The script only rejects obvious catch-alls such as `*`.
- The ruleset keeps its name, `Block force pushes on all branches`, even with exclusions.

## What it does not stop

- **An admin token can remove the rule.** Give your agent a token without admin rights, and run this script with a separate one.
- **Non-default branches can be deleted**, and then pushed again with rewritten history under the same name.
- **It is one guardrail.** It does not replace least-privilege tokens, sandboxing, required reviews or backups.

If your plan does not support rulesets on private repositories, no script can add them. Least-privilege tokens, local hooks and backup mirrors are the fallback.

## Upgrading from the May 2026 version

The first version targeted `refs/heads/*`. In GitHub's patterns `*` does not match `/`, so branches such as `feature/x` were not protected. It also blocked deletion of every branch it matched, which got in the way of cleaning up merged branches.

```bash
./protect-repos.sh --audit <your-user-or-org>             # find affected repositories
./protect-repos.sh --update --dry-run <your-user-or-org>  # preview the repair
./protect-repos.sh --update <your-user-or-org>            # repair them
```

## More

- [ARTICLE.md](./ARTICLE.md): why prompts are not a security boundary
- Ideas for later: JSON audit output, more policies than force-push protection
- Issues and pull requests are welcome. [MIT license](./LICENSE).

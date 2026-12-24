# actions

IMPROBABILItea's shared GitHub Actions and reusable workflows, for its repositories and those
of the GitHub organizations it works in.

Public on purpose: GitHub shares a private repository's actions only within its own
organization, and these serve several. So everything here is generic: no secret, no
credential, nothing about a particular product or client. What differs between repositories
comes from the caller's inputs and variables.

## Reusable workflows

| Workflow | What it does |
|---|---|
| [`terragrunt`](.github/workflows/terragrunt.yml) | A Terragrunt repository's pipeline: each pull request plans every unit with the read-only identity and keeps the plan files; its merge into `main` applies exactly those plans (a direct push, a stale or expired plan applies nothing), then checks that nothing is left to apply. No key: GitHub's OIDC token, through Workload Identity Federation on GCP, a web identity token file on AWS (`aws-web-identity`), the azurerm provider's own OIDC on Azure. The workflow's header has the contract with the calling repository. |
| [`gitops-release`](.github/workflows/gitops-release.yml) | The pull request that deploys a release on a GitOps repository: the release's tag in the values files that deploy it, on the component's own branch (`release/<component>`), so a later release updates the pull request waiting and a closed one skips its version. Through a GitHub App installed on the GitOps repository only. The workflow's header has the contract with the calling repository. |

## Actions

| Action | What it does |
|---|---|
| [`google-chat-release`](google-chat-release/action.yml) | Announces a release in a Google Chat space, through an incoming webhook: a published GitHub release (the version, its notes, buttons to the release and to the pull request that deploys it), or a version waiting for approval in its release pull request. |

## Using them

Pin the release, never a branch. A reusable workflow is a job of its own; the caller schedules
it and grants its permissions.

A Terragrunt repository's whole pipeline, the units under `live/` and the identity chosen by the
root configuration (`TG_PLAN_ONLY=true` on the pull request's plan):

```yaml
name: terraform

on:
  pull_request:
  push:
    branches: [main]
  workflow_dispatch:

permissions: {}

jobs:
  terragrunt:
    uses: improbabilitea/actions/.github/workflows/terragrunt.yml@v1.0.0
    permissions:
      contents: read
      id-token: write
      actions: read
      pull-requests: read
    with:
      workload-identity-provider: ${{ vars.WIF_PROVIDER }}
```

How the apply knows it applies the reviewed plan: the plan's artifact is named after a key, the
SHA-256 of the git tree entries of the applied code (`key-paths`: `live`, `modules`, `mise.toml`)
and of the calling workflow's file, on the pull request's merge result. At the merge, the apply
recomputes the key on the merge commit and takes only the artifact of a successful plan run, on
a commit of that pull request, with the same key: same key, same code. The calling workflow's
file pins this workflow's version, so a new version of the pipeline is a new plan.

Other inputs (the workflow's header has them all):

- `filters`: units left out of CI (`!./bootstrap`), one per line;
- `plan-env`: how the root configuration picks the read-only identity, if not `TG_PLAN_ONLY=true`;
- `gcloud-components`: for a provider that runs gcloud (`gke-gcloud-auth-plugin`);
- `environment`: the apply job's GitHub environment (deployment history, protection rules); it
  changes the OIDC token's subject;
- `runs-on`: `ubuntu-24.04` by default.

On AWS, `aws-web-identity: true` instead of `workload-identity-provider`: the root configuration
sets `AWS_ROLE_ARN` per unit. On Azure, neither: it sets `ARM_USE_OIDC=true` and `ARM_CLIENT_ID`
per unit.

A provider with no OIDC federation (Cloudflare, say) reads a token from the environment:
`env-secrets` names the caller's secrets to export, under their own names, in the steps that run
OpenTofu only (not the module tests, not Checkov). One name, two tokens: the repository's secret
holds the read-only one, for the pull request's plan; the `environment`'s secret of the same
name the read-write one, which GitHub gives the apply job instead.

```yaml
jobs:
  terragrunt:
    uses: improbabilitea/actions/.github/workflows/terragrunt.yml@v1.1.0
    permissions: { contents: read, id-token: write, actions: read, pull-requests: read }
    secrets: inherit
    with:
      environment: common
      aws-web-identity: true
      env-secrets: CLOUDFLARE_API_TOKEN
```

[Checkov](https://www.checkov.io) checks every pull request's plans: the resources as they will
be, whichever module makes them. By default (`checkov: report`) the failed checks go to the
job's summary and the plan passes; `checkov: enforce` fails the plan, and so the apply, while a
check fails; `checkov: off` skips it. A repository skips the checks that do not apply to it in
`.checkov.yaml`, next to its `mise.toml`, each with its reason:

```yaml
skip-check:
  - CKV_GCP_62 # access logs: the state bucket is read only by CI
```

A repository with several clouds keeps each one's skips next to its units: a `.checkov.yaml`
in a top folder of `units-directory` (`live/aws/.checkov.yaml`, `live/gcp/.checkov.yaml`) adds
its `skip-check` to the root's; only `skip-check` is read there. The step logs the merged list.

After a release: the pull request that deploys it, then the announcement.

```yaml
deploy:
  needs: [release, publish]
  permissions:
    contents: read
  uses: improbabilitea/actions/.github/workflows/gitops-release.yml@v1.2.0
  with:
    repository: my-org/my-gitops
    component: backend
    tag: ${{ needs.release.outputs.tag }}
    # <file> <yq path>: a tag, or an image reference that ends in one.
    values: |
      values/backend.values.yaml .image.tag
    client-id: ${{ vars.RELEASER_APP_CLIENT_ID }}
  secrets:
    private-key: ${{ secrets.RELEASER_APP_PRIVATE_KEY }}

announce:
  needs: [release, publish, deploy]
  if: ${{ !cancelled() && needs.publish.result == 'success' }}
  runs-on: ubuntu-24.04
  permissions:
    contents: read
  steps:
    - uses: improbabilitea/actions/google-chat-release@v1.2.0
      with:
        webhook: ${{ secrets.GOOGLE_CHAT_WEBHOOK }}
        tag: ${{ needs.release.outputs.tag }}
        pull-request: ${{ needs.deploy.outputs.pull-request }}
```

Before a release: the version that waits for approval, announced when it is new (the release pull
request opened, or its version changed) and not at every push that updates its notes. With
release-please, the pull request's title before and after it runs tells:

```yaml
release:
  # …
  outputs:
    proposed: >-
      ${{ steps.release.outputs.prs_created == 'true'
      && fromJSON(steps.release.outputs.pr).title != steps.before.outputs.title
      && fromJSON(steps.release.outputs.pr).number || '' }}
  steps:
    - id: before
      env:
        GH_TOKEN: ${{ github.token }}
        GH_REPO: ${{ github.repository }}
      run: |
        title=$(gh pr list --label 'autorelease: pending' --json title --jq '.[0].title // ""')
        echo "title=$title" >> "$GITHUB_OUTPUT"
    - id: release
      uses: googleapis/release-please-action@v5

announce-proposed:
  needs: release
  if: needs.release.outputs.proposed != ''
  runs-on: ubuntu-24.04
  permissions:
    pull-requests: read
  steps:
    - uses: improbabilitea/actions/google-chat-release@v1.3.0
      with:
        webhook: ${{ secrets.GOOGLE_CHAT_WEBHOOK }}
        release-pull-request: ${{ needs.release.outputs.proposed }}
```

Dependabot (`package-ecosystem: github-actions`) opens a pull request in each repository for
every new release, reusable workflows included: a change here reaches a repository through
its own pull request and its own CI, never all of them at once.

## Releasing

One version for the whole repository, [semver](https://semver.org): a fix is a patch, a new
action, workflow or input a minor, a change consumers must follow (an input removed, a
behavior changed) a major. After the merge to `main`, once its CI is green:

```bash
git tag -a v1.0.1 -m "v1.0.1" && git push origin v1.0.1
gh release create v1.0.1 --generate-notes
```

A release is never moved or deleted: consumers and their Dependabot rely on it. The
repository holds it so: a `v*` tag cannot be updated or deleted (a ruleset), a published
release and its assets cannot change (immutable releases), and `main` changes only through a
squash-merged pull request whose checks passed (a ruleset).

## Changing a workflow

- Commits and pull request titles: [Conventional Commits](https://www.conventionalcommits.org).
- `terragrunt-fixture.yml` runs the terragrunt workflow on its fixture as consumers run it: the
  plan on the pull request, the apply of that plan at its merge. `ci.yml` lints the workflows
  with actionlint.
- Actions other than GitHub's (`actions/*`) and Docker's (`docker/*`) are pinned by commit, with
  the version in a comment (`@<sha> # vX.Y.Z`): what runs here runs in every consumer's job,
  with its permissions, and a tag can be moved. Dependabot updates both.

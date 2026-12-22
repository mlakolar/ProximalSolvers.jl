# Developing the minimal dense core

ProximalBase comes from the General registry, compat `"0.6"`. Change the release recorded in
`Manifest-v1.10.toml` only in a reviewed integration PR, and do not commit a Git or path source for it.
The [support matrix](docs/src/support.md) lists supported solver and problem
combinations. Unsupported features need separate reviewed restoration PRs.
No version bump or release follows from the reduction.

```sh
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia scripts/test.jl --tier=quick --jobs=2
julia scripts/test.jl --tier=full --jobs=2
python3 scripts/check_naming.py
python3 benchmark/check_analysis.py
python3 -I benchmark/sparse_cd/check_analysis.py
python3 -B benchmark/external/coordinatedescent/check_analysis.py
python3 -B benchmark/campaigns/stage2b/test_migration_compare.py
python3 -B benchmark/campaigns/stage2b/test_stage2b_files.py
python3 -B benchmark/campaigns/stage2b/test_stage2b_campaign.py
python3 -B benchmark/campaigns/stage2b/probes/test_check_reset_probes.py
```

Building the documentation and regenerating its figures require Julia 1.11 or later, because
`docs/Project.toml` uses `[sources]`. This requirement concerns the documentation environment; the
package remains compatible with Julia 1.10.8, and standalone examples run with the package environment.

```sh
julia --project=docs -e 'using Pkg; Pkg.develop(path=pwd()); Pkg.instantiate()'
julia --project=docs docs/make.jl
```

The four Stage 2B suites also run in the `Benchmark analysis controls` job, which is required through `PR required jobs`: the comparator and campaign suites each in a leg of their own, the other two in the `controls` leg. Run
`test_stage2b_campaign.py` in a full-history clone: its fingerprint tests read two pinned commits and fail
without them, and CI also fails on any skipped test.

Every pull request builds and checks the documentation on Linux Julia 1 with a
read-only token. Download the rendered HTML from the
`documentation-linux-current-julia` Actions artifact. For same-repository,
non-draft PRs, a separate publisher places the validated pages at
`https://mlakolar.github.io/ProximalSolvers.jl/previews/PR<NUMBER>/`. The URL
appears in the `Publish PR documentation preview` job summary after publishing.
Fork PRs and draft PRs build docs but do not publish previews. The privileged
publisher checks out `gh-pages`, never executes PR code, and has no
`DOCUMENTER_KEY`; master and `v*` releases retain their existing protected
deployment path.

Pkg.test defaults to full. Test tiers are cumulative and fail-closed: every
regular test appears exactly once; missing/duplicate/unlisted files and empty
selections fail. Every source has an explicit risk rule; unknown source defaults
full. Changed tests run alongside the chosen tier; labels only raise it. All
13 shared source files currently require full. Generic discovery, runner,
verdict/gate and benchmark-analysis controls remain active.

Separately approved PR #241 selects stable Julia1 Linux x64 only for every tier.
Keep the exact `PR required jobs`, `PR merge gate` and Documentation semantics,
required Linux full validation on master, coverage and policy/provenance-aware
nightly behavior. Required pull request CI stays on Linux; macOS and Windows run
nightly (see below), not as required checks, so a green required run does not
validate those platforms, and minimal Linux green does not prove legacy algorithms
still work.
Historical full-suite/platform measurements and the deferred macOS C0 warm
convergence failure remain in docs/audit/historical-full-testing.md.

A separate `Nightly` workflow runs the full suite, scheduled daily, as four legs with a job each: Linux
with Julia 1.10, and Linux, macOS ARM and Windows with Julia 1. It is not a required check. On
scheduled and manual runs it attempts to open an issue, or comment on the open one, for a failing
leg; pull request runs open none. See "Nightly compatibility runs" in `test/TESTING.md`.
To move to another ProximalBase 0.6 patch release, see "The ProximalBase release" below.

CD preserves private PB SparseIterate storage/compaction, full-active scheduling,
Fisher–Yates/RNG ownership, native residual/lazy curvature, scalar prox_block and
default random momentum/restarts/cache refresh. PGD keeps native LS image math,
TFOCS modes, fused prox, FASTA/x/objective OR stopping, trace/callback/counts and
last-accepted rollback. APG (`AccProxGradDescent`) reuses the LS image model, the
gradient engine, the stopping rules and the result type, with its own k/(k+3)
extrapolation, objective-increase restart and backtracking that accepts a step only
when the LS bound is certified by rounding-error bounds under the assumptions stated
in the implementation notes; its
tests in `test/accelerated_pgd.jl` check accuracy against BigFloat references from
the raw data, never only against CD or PGD; `test/elasticnet.jl` checks its `ElasticNet` solves with PGD and APG against BigFloat references from the raw data. Retain C0 numerical fixtures unchanged. Test correctness
independently using raw objective/KKT and analytic/finite-support references.
The nonfinite-CD-objective refusal is a separate bounded guard, not range recovery.

A native Float32 scaled cyclic regression is known to hit its pass limit despite
an accurate point; preserve the historical warning/status rather than loosen
tolerances or pretend success. Float32 precision and convergence semantics are
separate from independent accuracy checks.

Preserve immutable archive refs and separate legacy/full. Existing PRs
#134/#231/#233/#237 and working-sets remain independent histories. Escalate
unexplained finite trajectory, precision/stopping/storage or performance tradeoffs.
Every CI run executes `julia --startup-file=no --project=@stdlib
scripts/paired_master_diagnostics.jl` in the gated analysis job, even when the
main test tier is none or nightly full tests are reused. It fetches the immutable PB
commit and reduced PS baseline of side A, and for side B the tag of the registered PB release, accepted
only with the registry tree in `Manifest-v1.10.toml`. It checks actual loaded paths, clean
Git HEADs and source digests, then compares fresh child-process diagnostics.
Version-only fingerprints or unverified sibling checkouts are insufficient. Old workspace helper scripts
are historical conveniences, not proof a sibling directory is current master.

## The ProximalBase release

`Project.toml` and `docs/Project.toml` have the compat `"0.6"` and no `[sources]` entry for ProximalBase.
Julia 1.10 resolves the release in the tracked `Manifest-v1.10.toml`; later versions resolve the newest
registered 0.6 patch. The quick test in `test/aqua.jl` checks this policy, and the formal benchmarks
use the release in `Manifest-v1.10.toml` on every version. To adopt a new patch release, in a dedicated
PR with the full tiers on both Julia versions:

```sh
julia +1.10 --startup-file=no --project=. -e 'using Pkg; Pkg.update("ProximalBase")'
```

Check that the diff changes only the ProximalBase entry, compare its `git-tree-sha1` with the tree of the
release tag, and update `PB_VERSION` and `PB_TREE` in `test/aqua.jl` and `test/benchmark_formal.jl`.

`scripts/instantiate.jl` instantiates from the registry. Its `--workspace` option develops sibling
`master` checkouts instead and is an explicit override for local work.

## Local ProximalBase preflight

After switching integration branches or changing the ProximalBase release, run this
from the repository root before a long local run or submitting work to Discovery.
Use the same Julia binary or launcher channel as the run.

```sh
julia --startup-file=no --project=@stdlib scripts/check_local_pb_pin.jl
```

The checker inspects the effective local manifest selected by that Julia version
and complements the policy test and CI's exact-source diagnostics. `MATCH` confirms that
the local manifest takes ProximalBase from the registry, at a release the compat entry admits, with the
tree that `Manifest-v1.10.toml` or, for another version, the installed registry records. `MISSING` is normal before
instantiation or when Julia 1.10 uses the tracked baseline. `STALE` reports a Git source, for example
from the former commit pin, or a version outside the compat. Use
`--strict` to fail on `STALE`, `UNVERIFIABLE`, or `PATH / DEV WORKSPACE`.
Add `--allow-path` when you deliberately use a `Pkg.develop` workspace. In a canary checkout, which
declares a Git source, the checker compares the manifest with that commit.

For a stale untracked manifest, move the reported file to a backup outside the
repository. From the repository root, run the following with the same Julia
binary or channel. Rerun the checker after instantiation, then run the import
smoke test. For `Manifest-v1.10.toml` tracked by Git, follow the policy
above and keep the file in place.

```sh
julia --startup-file=no --project=. -e 'using Pkg; Pkg.instantiate()'
julia --startup-file=no --project=. -e 'using ProximalBase, ProximalSolvers'
```

Run the standalone fixtures with
`julia --startup-file=no --project=@stdlib scripts/test_check_local_pb_pin.jl`.

### Advisory ProximalBase canary

A canary tests an unreleased ProximalBase commit, by default from `release/0.6`. It re-adds a Git source
temporarily, in a disposable ProximalSolvers checkout that is never committed, with separate Julia
depots on Slurm. Set `PB_BRANCH=master` to look ahead to the next ProximalBase version; a failure there
does not affect 0.6 development.

```sh
set -eu
PB_BRANCH=${PB_BRANCH:-release/0.6}
git clone --branch "$PB_BRANCH" --single-branch https://github.com/mlakolar/ProximalBase.jl.git
PS_CANARY_PROXIMALBASE_REV=$(git -C ProximalBase.jl rev-parse HEAD)
PS_CANARY_PROXIMALBASE_TREE=$(git -C ProximalBase.jl rev-parse 'HEAD^{tree}')
export PS_CANARY_PROXIMALBASE_REV PS_CANARY_PROXIMALBASE_TREE
printf '%s\n' "$PS_CANARY_PROXIMALBASE_REV" "$PS_CANARY_PROXIMALBASE_TREE"
git -C ProximalSolvers.jl rev-parse HEAD 'HEAD^{tree}'
```

In the disposable checkout, add the source to the root `Project.toml` (and to `docs/Project.toml`'s
`[sources]` for a docs build), and regenerate `Manifest-v1.10.toml` with Julia 1.10:

```sh
cd ProximalSolvers.jl
printf '\n[sources]\nProximalBase = {rev = "%s", url = "https://github.com/mlakolar/ProximalBase.jl"}\n' \
  "$PS_CANARY_PROXIMALBASE_REV" >> Project.toml
julia +1.10 --startup-file=no --project=. -e 'using Pkg
  Pkg.add(url="https://github.com/mlakolar/ProximalBase.jl", rev=ENV["PS_CANARY_PROXIMALBASE_REV"])'
```

If the commit's version is outside `"0.6"`, as on `master`, first widen the ProximalBase compat of that
checkout (for example to `"0.6, 0.7"`). Check the resolved source and the dependency changes. The two
exported variables declare the canary: with them, `test/aqua.jl` and `test/benchmark_formal.jl` require
exactly this commit and tree; without them, both fail on the Git source. Keep the normal package
checkout and CI configuration outside the canary.

Submit separate jobs from the disposable root for Julia 1.10.13 and 1.13.4,
with both variables in each job's environment. Select the intended Julia
binary and give each job its own depot.

```bash
set -euo pipefail
: "${PS_CANARY_PROXIMALBASE_REV:?}" "${PS_CANARY_PROXIMALBASE_TREE:?}" "${SLURM_CPUS_PER_TASK:?}"
export JULIA_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1
julia --startup-file=no --project=. -e 'using Pkg; Pkg.instantiate()'
julia --startup-file=no --project=. scripts/check_local_pb_pin.jl --strict
julia --startup-file=no --project=. -e '
  using Pkg, TOML, ProximalBase, ProximalSolvers
  source = TOML.parsefile("Project.toml")["sources"]["ProximalBase"]
  manifest = TOML.parsefile(Base.project_file_manifest_path(abspath("Project.toml")))
  entry = only(manifest["deps"]["ProximalBase"])
  tree = bytes2hex(Pkg.GitTools.tree_hash(dirname(dirname(pathof(ProximalBase)))))
  @show VERSION pathof(ProximalBase) pathof(ProximalSolvers) tree
  @assert source["rev"] == entry["repo-rev"] == ENV["PS_CANARY_PROXIMALBASE_REV"]
  @assert tree == entry["git-tree-sha1"] == ENV["PS_CANARY_PROXIMALBASE_TREE"]
  @assert realpath(pathof(ProximalSolvers)) == realpath("src/ProximalSolvers.jl")'
julia --startup-file=no --check-bounds=yes scripts/test.jl --jobs="$SLURM_CPUS_PER_TASK" \
  aqua core_contracts group_pgd linf logistic_pgd multiresponse_cd
for tier in quick standard full; do
  julia --startup-file=no --check-bounds=yes scripts/test.jl \
    --jobs="$SLURM_CPUS_PER_TASK" --tier="$tier"
done
```

Keep the job logs, including the exact revisions, commands and per-file results. Investigate source-policy
failures separately from solver and numerical failures. Compare affected
ordinary solver paths at matched accuracy on Julia 1.13.4, using a paired run
and an A/A control when the upstream range touches performance-sensitive code.
A passing canary changes nothing in this repository: ProximalSolvers moves when the release is
registered.

## Julia performance and correctness

Use Julia 1.13.4 for performance benchmarks and optimization decisions.
Use Julia 1.10.13 to verify correctness. Performance parity on Julia 1.10.13
is outside the performance gate.

Investigate and escalate repeatable slowdowns above 5% on ordinary Julia 1.13
paths. Compare equivalent workloads and consider the absolute cost and how
often the workload runs. Prioritize bottlenecks on Julia 1.13.4. Add
version-specific complexity only when it delivers a substantial improvement
on Julia 1.13.

## Rebuild provenance and repository maintenance

The current `master` is a reviewed minimal solver core; `refactor/minimal-core`
records its reduction, and `compat/minimal-core-pb-master` isolates the
ProximalBase integration. `legacy/full` is a working reference, not a
branch to merge wholesale. The protected
`archive/full-before-reset-2026-11-10` and
`archive/pre-rebuild-2026-11-10` refs preserve the complete
snapshot `9be1773e911a44ec21d49df28cb01fea37c4316e`.
Restore capabilities selectively with focused numerical checks.

ProximalBase is a registered dependency; `Manifest-v1.10.toml` records its release.
The isolated historical comparison baseline is
`e8a45a8a6ffe2a6f92d83c4c77d62a9b7631e291`.
Every relevant CI run performs exact-source independent probes in
isolated environments, including documentation-only runs. The
[PB integration record](docs/audit/minimal-core-pb-integration.md),
[test provenance](docs/audit/minimal-core-test-provenance.md) and
[reduction evidence](docs/audit/minimal-core-reduction.md) record
the reconstruction and coverage.

Current required rebuild CI uses stable Julia on Linux x64 (its macOS/Windows
jobs were disabled under separately approved PR #241).
macOS and Windows run nightly, outside the required checks; a green required
run is not validation on those platforms.
Historical measurements and the deferred macOS C0 warm-convergence
case remain in the repository audits. No public release or
registry version decision follows automatically from the rebuild.
Existing release tags and preserved PR branches remain separate.

## Learn, Use and Contracts documentation

The site separates student lessons in `docs/src/learn/`, practitioner guidance in
the existing flat pages, and numerical specifications in `docs/src/contracts/`.
Read `AGENTS.md` and the contracts index before changing a routine. A full rule
belongs in one numbered clause; summaries elsewhere link to that clause. Clause
IDs are permanent, including retired clauses with explicit replacements.
A pull request that changes a Statement needs owner review and a linked test
change, or a Tests note explaining why none is needed. This migration reorganizes
documentation only; linking every existing testset to a clause is follow-up work.

### Support matrix updates

**Updating the matrix.** A pull request that adds or removes support for a combination
changes its cell and its tutorial link in the same pull request, together with the test
that backs the new cell. A pull request that adds a problem adds a row, a tutorial under
`examples/problems/` (or registers the path of its example) and its entry in the registry
in `docs/make.jl`.

### Documentation checks

```sh
python3 scripts/check_docs_layers.py
python3 -m unittest discover -s scripts -p 'test_docs*.py'
python3 scripts/docs_ledger.py verify-baseline --previous-ref origin/master
python3 scripts/docs_ledger.py check --structural
julia --project=docs docs/make.jl
python3 scripts/docs_ledger.py check-urls
```

The layer checker rejects missing clause metadata, duplicate or removed IDs and
missing Learn exercises. Word counts, long paragraphs and layer vocabulary are
review reports. The Documentation workflow runs these checks and the full
Documenter build, including the executable examples; a successful HTML build is
required before publishing a preview.

`docs/migration/baseline.json` records the immutable starting commit and original
text. The CSV maps each baseline block to its authoritative destination. During
the migration run `docs_ledger.py check` and `check_docs_layers.py --migration` as
well: these check retained executable blocks, integrated example scripts, source bytes
outside docstrings, and distinctive-token coverage. The full ledger check scans
authored documentation and actual help text for baseline code/math spans,
identifiers, issue references, error fragments, paths, and numbers with units or
exponents. It excludes migration records, tests, generated pages and hidden
comments. Missing information must be restored. An equivalent notation change
needs an exact, individually explained entry in `docs/migration/token-waivers.txt`
that identifies every originating block and replacement text in an existing
contract clause; stale or unsupported waivers fail. Use
`python3 scripts/docs_ledger.py check --token-report /tmp/docs-token-coverage.json`
to inspect all retained, waived and missing tokens. The Documentation workflow
preserves the report as an artifact during the introducing migration.

The workflow compares with the pull request base, pre-push commit, or default
branch for manual builds. It verifies the inventory against the recorded Git
snapshots when first introduced, then freezes that historical inventory and uses
structural checks on later changes. This keeps the
migration auditable without preventing subsequent reviewed development.
The URL check remains permanent: retained old pages and heading fragments are
checked against rendered HTML. New contracts, tests and behavior changes are
reviewed normally; the historical baseline is not regenerated to hide changes.

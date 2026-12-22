module AquaTest

using Test
using TOML
using ProximalSolvers
using Aqua

@testset "Aqua" begin
  Aqua.test_all(ProximalSolvers)
end

# ProximalBase comes from the General registry. Julia 1.10 resolves it from the tracked
# Manifest-v1.10.toml and later versions from Project.toml's [compat], so a Git or path override in
# Project.toml, docs/Project.toml or the manifest would replace the release without notice. This test
# runs in the required checks on Julia 1.
#
# The manifest records exactly the release named below (version and registry tree), which is also the
# release of the benchmark mode `pinned` (benchmark/setup.jl). Julia 1.11 and later may resolve another
# 0.6.x patch; test/benchmark_formal.jl compares the pair with what they resolve.
#
# A canary run against a ProximalBase commit (CONTRIBUTING.md) re-adds a source in a disposable
# checkout and sets PS_CANARY_PROXIMALBASE_REV and PS_CANARY_PROXIMALBASE_TREE. The check then
# requires exactly that commit and tree in both files. Without the variables every override fails, and
# with them a checkout on the registered release fails.
const PB_UUID = "0a755509-c5b1-5d6f-9b24-59bcda3c37a3"
const PB_URL = "https://github.com/mlakolar/ProximalBase.jl"
const PB_COMPAT = "0.6"
const PB_VERSION = "0.6.0"
const PB_TREE = "f780890ef6213e143f0f8a3c180cce808f8bc9b1"

# \A and \z: `$` would accept a final newline
const FULL_SHA = r"\A[0-9a-f]{40}\z"
full_sha(x) = x isa AbstractString && occursin(FULL_SHA, x)

table(x, key) = x isa AbstractDict ? get(x, key, nothing) : nothing

canary_settings() = haskey(ENV, "PS_CANARY_PROXIMALBASE_REV") || haskey(ENV, "PS_CANARY_PROXIMALBASE_TREE") ?
  (; rev = get(ENV, "PS_CANARY_PROXIMALBASE_REV", ""), tree = get(ENV, "PS_CANARY_PROXIMALBASE_TREE", "")) : nothing

"""
    provenance_problems(project, docs, manifest; canary = nothing) -> Vector{String}

Problems with where ProximalBase comes from in the parsed `Project.toml`, `docs/Project.toml` and
`Manifest-v1.10.toml`. In every mode the manifest has exactly one `deps.ProximalBase` entry, with
ProximalBase's UUID, a full `git-tree-sha1` and no `path`, `repo-subdir` or `entryfile`, and
`Project.toml` lists the same UUID in `[deps]`.

Without `canary`, neither project has a `[sources]` entry for ProximalBase, both have the compat
"0.6", and the manifest entry is the release `PB_VERSION` with the tree `PB_TREE`, without `repo-url` and
`repo-rev`. With
`canary = (; rev, tree)`, `Project.toml` and the manifest name exactly that commit of the
ProximalBase repository and that tree; compat, version and the documentation project are not examined.
"""
function provenance_problems(project::AbstractDict, docs::AbstractDict, manifest::AbstractDict; canary = nothing)
  problems = String[]
  problem(text) = push!(problems, text)
  table(table(project, "deps"), "ProximalBase") == PB_UUID ||
    problem("Project.toml [deps] does not list ProximalBase with uuid $PB_UUID.")
  source = table(table(project, "sources"), "ProximalBase")
  if canary === nothing
    source === nothing || problem("Project.toml has a [sources] override for ProximalBase.")
    table(table(docs, "sources"), "ProximalBase") === nothing ||
      problem("docs/Project.toml has a [sources] override for ProximalBase.")
    for (name, parsed) in (("Project.toml", project), ("docs/Project.toml", docs))
      table(table(parsed, "compat"), "ProximalBase") == PB_COMPAT ||
        problem("$name [compat] ProximalBase is not \"$PB_COMPAT\".")
    end
  else
    full_sha(canary.rev) && full_sha(canary.tree) ||
      problem("The canary needs a full commit and a full tree.")
    source == Dict("url" => PB_URL, "rev" => canary.rev) ||
      problem("Project.toml [sources] ProximalBase is not the canary commit.")
  end

  entries = table(table(manifest, "deps"), "ProximalBase")
  if !(entries isa AbstractVector) || length(entries) != 1 || !(only(entries) isa AbstractDict)
    problem("Manifest-v1.10.toml must have exactly one deps.ProximalBase entry.")
    return problems
  end
  entry = only(entries)
  get(entry, "uuid", nothing) == PB_UUID || problem("The manifest entry has another uuid.")
  full_sha(get(entry, "git-tree-sha1", nothing)) || problem("The manifest entry has no full git-tree-sha1.")
  for key in ("path", "repo-subdir", "entryfile")
    haskey(entry, key) && problem("The manifest entry has the key `$key`.")
  end
  if canary === nothing
    for key in ("repo-url", "repo-rev")
      haskey(entry, key) && problem("The manifest entry has the key `$key`: a Git source, not a registered release.")
    end
    (get(entry, "version", nothing), get(entry, "git-tree-sha1", nothing)) == (PB_VERSION, PB_TREE) ||
      problem("The manifest entry is not release $PB_VERSION with its registry tree $PB_TREE.")
  else
    get(entry, "repo-url", nothing) == PB_URL && get(entry, "repo-rev", nothing) == canary.rev &&
      get(entry, "git-tree-sha1", nothing) == canary.tree ||
      problem("The manifest entry is not the canary commit and tree.")
  end
  return problems
end

@testset "ProximalBase comes from the registry" begin
  # dirname(@__DIR__): the test files run in place under Pkg.test, as test/ci_gate.jl assumes
  root = dirname(@__DIR__)
  files = map(name -> TOML.parsefile(joinpath(root, name)), ("Project.toml", "docs/Project.toml", "Manifest-v1.10.toml"))

  # compared with an empty list, not `isempty`, so that a failure shows the problems
  @test provenance_problems(files...; canary = canary_settings()) == String[]

  # Controls on a fixture of each mode: one change, and the problem it must raise.
  tree, rev = PB_TREE, "bc9e888d09e5fc3c3feb35905dd7a14e70657fa5"
  released() = (Dict{String, Any}("deps" => Dict("ProximalBase" => PB_UUID), "compat" => Dict("ProximalBase" => "0.6")),
                Dict{String, Any}("sources" => Dict{String, Any}("ProximalSolvers" => Dict("path" => "..")),
                                  "compat" => Dict("ProximalBase" => "0.6")),
                Dict{String, Any}("deps" => Dict{String, Any}("ProximalBase" =>
                  [Dict{String, Any}("uuid" => PB_UUID, "version" => PB_VERSION, "git-tree-sha1" => tree)])))
  pinned(m) = only(m["deps"]["ProximalBase"])
  git(rev) = Dict{String, Any}("url" => PB_URL, "rev" => rev)
  function problems_after(change!; fixture = released, kwargs...)
    p, d, m = fixture()
    change!(p, d, m)
    return provenance_problems(p, d, m; kwargs...)
  end
  raises(text, change!; kwargs...) = any(occursin(text, s) for s in problems_after(change!; kwargs...))
  @test problems_after((p, d, m) -> nothing) == String[]

  for source in (git(rev), Dict("path" => "../ProximalBase.jl"), Dict("url" => PB_URL, "rev" => "master"))
    @test raises("Project.toml has a [sources]", (p, d, m) -> p["sources"] = Dict("ProximalBase" => source))
    @test raises("docs/Project.toml has a [sources]", (p, d, m) -> d["sources"]["ProximalBase"] = source)
  end
  for compat in ("0.5", "0.6, 0.7", "0.7")
    @test raises("Project.toml [compat]", (p, d, m) -> p["compat"]["ProximalBase"] = compat)
    @test raises("docs/Project.toml [compat]", (p, d, m) -> d["compat"]["ProximalBase"] = compat)
  end
  @test raises("docs/Project.toml [compat]", (p, d, m) -> delete!(d, "compat"))
  @test raises("[deps]", (p, d, m) -> delete!(p, "deps"))

  @test raises("exactly one", (p, d, m) -> delete!(m["deps"], "ProximalBase"))
  @test raises("exactly one", (p, d, m) -> push!(m["deps"]["ProximalBase"], copy(pinned(m))))
  @test raises("another uuid", (p, d, m) -> pinned(m)["uuid"] = "00000000-0000-0000-0000-000000000000")
  for key in ("path", "repo-subdir", "entryfile", "repo-url", "repo-rev")
    @test raises("`$key`", (p, d, m) -> pinned(m)[key] = "x")
  end
  for bad in ("0.6.0-DEV", "0.6.0+1", "0.6.1", "0.5.4", "0.7.0", "0.7.0-DEV", "x", 6)
    @test raises("not release", (p, d, m) -> pinned(m)["version"] = bad)
  end
  # another valid tree under the release's version: the former Git pin
  @test raises("not release", (p, d, m) -> pinned(m)["git-tree-sha1"] = "e3aa6977485dbe9b40b7fd6bec8ae4742cc3a8f3")
  for bad in (tree[1:12], uppercase(tree), tree * "\n", 0)
    @test raises("full git-tree-sha1", (p, d, m) -> pinned(m)["git-tree-sha1"] = bad)
  end
  @test raises("full git-tree-sha1", (p, d, m) -> delete!(pinned(m), "git-tree-sha1"))

  # The canary: exactly the declared commit and tree in both files.
  function candidate()
    p, d, m = released()
    p["sources"] = Dict("ProximalBase" => git(rev))
    merge!(pinned(m), Dict("repo-url" => PB_URL, "repo-rev" => rev, "version" => "0.7.0-DEV"))
    return p, d, m
  end
  canary = (; rev, tree)
  @test problems_after((p, d, m) -> nothing; fixture = candidate, canary) == String[]
  @test !isempty(problems_after((p, d, m) -> nothing; fixture = candidate))   # undeclared
  @test !isempty(problems_after((p, d, m) -> nothing; canary))                # declared, not installed
  other = "0"^40
  @test raises("not the canary commit", (p, d, m) -> p["sources"]["ProximalBase"]["rev"] = other; fixture = candidate, canary)
  @test raises("not the canary commit", (p, d, m) -> p["sources"]["ProximalBase"]["subdir"] = "x"; fixture = candidate, canary)
  @test raises("canary commit and tree", (p, d, m) -> pinned(m)["repo-rev"] = other; fixture = candidate, canary)
  @test raises("canary commit and tree", (p, d, m) -> pinned(m)["git-tree-sha1"] = other; fixture = candidate, canary)
  @test raises("`path`", (p, d, m) -> pinned(m)["path"] = "x"; fixture = candidate, canary)
  @test raises("full commit", (p, d, m) -> nothing; fixture = candidate, canary = (; rev = "master", tree))
end

end

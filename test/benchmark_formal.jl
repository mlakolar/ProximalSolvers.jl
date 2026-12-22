module BenchmarkFormalTest

using Test, LinearAlgebra, Random
import ProximalBase, ProximalSolvers

# The formal harness (benchmark/run.jl with problems.jl, certificates.jl and cases.jl) on the
# current core (#110): which cases are supported or deferred, their inputs, solvers,
# certificates and resets, the source checks, and one small set of formal records checked by
# benchmark/validate.py. Timings are recorded but never compared.
const BENCHMARK = joinpath(dirname(@__DIR__), "benchmark")
const H = Module(:FormalHarness)
Core.eval(H, :(include(path) = Base.include($H, path)))   # run.jl includes its siblings
# run.jl loads standard libraries (SHA, Statistics, Profile) that its own environment lists
# (benchmark/Project.toml) but the package's test target does not; adding them there would
# change the project hash of the committed manifests. They are loaded from the standard
# library directory for this include only.
let added = !("@stdlib" in LOAD_PATH)
  added && push!(LOAD_PATH, "@stdlib")
  try
    Base.include(H, joinpath(BENCHMARK, "run.jl"))
  finally
    added && filter!(!=("@stdlib"), LOAD_PATH)
  end
end
call(f, args...; kwargs...) = Base.invokelatest(f, args...; kwargs...)
groups() = collect(H.CASE_GROUPS)
catalog(suite = "quick"; deferred = false) = call(H.build_catalog, suite, groups(); deferred)
spec(id) = only(filter(s -> s.meta.id == id, catalog("extended")))
spec_deferred(id) = only(filter(s -> s.meta.id == id, catalog("extended"; deferred = true)))
# The registered ProximalBase release that Manifest-v1.10.toml records.
const PB_VERSION = "0.6.0"
const PB_TREE = "f780890ef6213e143f0f8a3c180cce808f8bc9b1"
const PB_URL = "https://github.com/mlakolar/ProximalBase.jl"
# A development commit before that release and its tree, for the checks of a Git source.
const OLD_REV = "bc9e888d09e5fc3c3feb35905dd7a14e70657fa5"
const OLD_TREE = "e3aa6977485dbe9b40b7fd6bec8ae4742cc3a8f3"
# A canary run on a ProximalBase commit declares it (CONTRIBUTING.md; test/aqua.jl checks the files).
const CANARY_REV = get(ENV, "PS_CANARY_PROXIMALBASE_REV", "")
const CANARY_TREE = get(ENV, "PS_CANARY_PROXIMALBASE_TREE", "")
const CANARY = !isempty(CANARY_REV)
const GROUP_VARIANTS = ("block-f32", "block-f64", "warm-block-f32", "warm-block-f64")
const TWO_COLUMN_IDS = ["cd/group-lasso-m2/cd/$variant/call" for variant in GROUP_VARIANTS]

const QUICK = sort!(vcat(
  ["cd/$p/cd/$(w)$i-$t/call" for (p, ws) in (("lasso", ("",)), ("lasso-B", ("", "warm-")))
   for w in ws for i in ("dense", "sparse") for t in ("f32", "f64")],
  ["gradient/$p/$solver/$(w)dense-$t/call" for solver in ("pg", "apg")
   for (p, ws) in (("lasso", ("",)), ("lasso-B", ("", "warm-"))) for w in ws for t in ("f32", "f64")],
  ["cd/group-lasso/cd/$variant/call" for variant in GROUP_VARIANTS], TWO_COLUMN_IDS,
  ["cd/lasso-dense/cd/R/call", "gradient/lasso/pg/R/call"]))

@testset "supported and deferred cases" begin
  quick, extended = catalog(), catalog("extended")
  @test [s.meta.id for s in quick] == QUICK
  @test length(extended) == 66
  @test issubset(Set(s.meta.id for s in quick), Set(s.meta.id for s in extended))
  deferred = catalog("extended"; deferred = true)
  @test length(deferred) == 100
  @test all(s -> call(H.case_available, s), extended)
  @test all(s -> !isempty(call(H.missing_requirements, s)), deferred)
  # 102 historical IDs (2 supported, 100 deferred), 40 current-core IDs, the 8 group-lasso IDs of
  # CDSolver on a BlockIterate (#275, #387, quick suite), the 10 Float64 `acc-` IDs of PGD and APG
  # (#314, extended suite only) and the 6 weighted-lasso IDs (#331, extended suite only), all distinct.
  ids = [s.meta.id for s in vcat(extended, deferred)]
  @test allunique(ids) && length(ids) == 166
  group = sort!(vcat(["cd/group-lasso/cd/$variant/call" for variant in GROUP_VARIANTS], TWO_COLUMN_IDS))
  @test sort!(filter(id -> occursin("block-f", id), ids)) == group
  # The historical group-lasso case stays deferred: it needs gap stopping.
  @test "cd/group-lasso/cd/tight/call" in [s.meta.id for s in deferred]
  acc = sort!(["gradient/$p/$solver/acc-$(w)dense-f64/call" for solver in ("pg", "apg")
               for (p, ws) in (("lasso", ("",)), ("lasso-B", ("", "warm-")), ("lasso-C", ("",)),
                               ("lasso-D", ("",))) for w in ws])
  weighted_acc = ["gradient/lasso-weighted/$solver/acc-dense-f64/call" for solver in ("pg", "apg")]
  @test sort!(filter(id -> occursin("/acc-", id), ids)) == sort!(vcat(acc, weighted_acc))
  @test all(id -> id in [s.meta.id for s in extended], acc)
  # the 6 weighted-lasso IDs, extended suite only
  weighted = sort!(vcat(["cd/lasso-weighted/cd/$i-$t/call" for i in ("dense", "sparse") for t in ("f32", "f64")], weighted_acc))
  @test sort!(filter(id -> occursin("lasso-weighted", id), ids)) == weighted
  @test all(id -> id in [s.meta.id for s in extended] && !(id in [s.meta.id for s in catalog()]), weighted)
  for id in ("cd/lasso-dense/cd/B/call", "cd/lasso-dense/cd/R/workspace", "admm/lasso/admm/R/call",
             "gradient/lasso/apg/tight/call", "paths/lasso/cd/grid8/call", "cd/lasso-csc/cd/B/call")
    @test id in ids && !(id in [s.meta.id for s in extended])
  end
  # Requirements, not type names, gate a case: CDSolver exists, but its gap stopping does not.
  @test isdefined(ProximalSolvers, :CDSolver)
  @test "CDSolver: duality-gap stopping (gaptol > 0)" in call(H.missing_requirements, spec_deferred("cd/lasso-dense/cd/B/call"))
  @test "cd:block_iterate" in H.CAPABILITIES
  @test call(H.describe_requirement, "cd:block_iterate") ==
        "CDSolver: BlockIterate iterate with a GroupNormL2 penalty"
  @test call(H.missing_requirements, spec_deferred("cd/group-lasso/cd/tight/call")) ==
        ["CDSolver: GroupNormL2 on an AtomIterate", "CDSolver: duality-gap stopping (gaptol > 0)"]
  @test spec("cd/group-lasso/cd/block-f32/call").requires == ["cd", "cd:block_iterate", "cd:float32"]
  @test spec("cd/group-lasso/cd/warm-block-f64/call").requires == ["cd", "cd:block_iterate"]
  for (id, variant) in zip(TWO_COLUMN_IDS, GROUP_VARIANTS)
    pair, four = spec(id), spec("cd/group-lasso/cd/$variant/call")
    @test pair.requires == four.requires
    @test pair.meta.variant == variant && pair.meta.suite == "quick"
    @test pair.meta.solver == "cd" && pair.meta.target == four.meta.target
  end
  # Targets per precision; current-core variants name the iterate and precision.
  for s in extended
    s.meta.variant == "R" && continue
    @test s.meta.target == (endswith(s.meta.variant, "f32") ? 1e-5 : 1e-8)
    @test s.meta.measure == "relative_gap" && s.meta.phase == "call"
  end
end

@testset "deferred requests" begin
  @test_throws ArgumentError call(H.check_deferred_request, "cd/lasso-dense/cd/B/call", "quick", groups())
  @test_throws ArgumentError call(H.check_deferred_request, "admm/*", "quick", groups())
  err = try
    call(H.check_deferred_request, "admm/lasso/admm/R/call", "quick", groups())
  catch e
    e
  end
  @test occursin("solver ADMMSolver", sprint(showerror, err)) && occursin("PS_LIST=deferred", sprint(showerror, err))
  @test call(H.check_deferred_request, "cd/lasso-dense/cd/*", "quick", groups()) ==
        ["cd/lasso-dense/cd/B/call", "cd/lasso-dense/cd/B/workspace", "cd/lasso-dense/cd/R/workspace"]
  @test isempty(call(H.check_deferred_request, "cd/lasso/cd/dense-f64/call", "quick", groups()))
  # The runner refuses at startup (exit 3) before any record, also for a group with no supported case.
  mktempdir() do dir
    for env in ("PS_CASES" => "cd/lasso-dense/cd/B/call", "PS_GROUPS" => "admm")
      withenv(env, "PS_OUTPUT" => dir, "PS_LIST" => "true") do
        @test redirect_stdio(() -> call(H.main); stderr = devnull) == 3
      end
    end
    @test isempty(readdir(dir))
  end
end

@testset "inputs: stable, shared and exact per precision" begin
  hash(id, rep = 1) = call(spec(id).make, rep).problem_hash
  # The same inputs for CD and PGD, dense and sparse starts; selection does not change them.
  @test hash("cd/lasso/cd/dense-f64/call") == hash("cd/lasso/cd/sparse-f64/call") ==
        hash("gradient/lasso/pg/dense-f64/call")
  @test hash("cd/lasso-B/cd/warm-sparse-f32/call") == hash("gradient/lasso-B/pg/warm-dense-f32/call")
  @test hash("cd/lasso/cd/dense-f64/call") == hash("cd/lasso/cd/dense-f64/call")
  @test hash("cd/lasso/cd/dense-f64/call", 1) != hash("cd/lasso/cd/dense-f64/call", 2)
  @test hash("cd/lasso/cd/dense-f64/call") != hash("cd/lasso/cd/dense-f32/call")
  @test hash("cd/lasso-B/cd/dense-f64/call") != hash("cd/lasso-B/cd/warm-dense-f64/call")
  @test hash("cd/group-lasso/cd/block-f64/call") != hash("cd/group-lasso/cd/block-f32/call")
  @test hash("cd/group-lasso/cd/block-f64/call") != hash("cd/group-lasso/cd/warm-block-f64/call")
  @test hash("cd/group-lasso/cd/block-f64/call") == hash("cd/group-lasso/cd/block-f64/call")
  @test hash("cd/group-lasso/cd/block-f64/call") != hash("cd/lasso/cd/dense-f64/call")
  a = call(H.regression_problem, 1, "extended/design-B"; n = 240, p = 160, design = :B)
  a32 = call(H.core_problem, a, Float32)
  @test eltype(a32.X) == Float32 && a32.X == Float32.(a.X) && iszero(a32.start)
  exact = call(H.exact_problem, a32)
  @test exact.X isa Matrix{Float64} && Float32.(exact.X) == a32.X && exact.λ == Float64(Float32(a.λ))
  # The warm start is the independently certified solution at 1.25λ.
  w = call(H.warm_start, a)
  @test count(!iszero, w) > 0
  @test call(H.lasso_certificate, a.X, a.y, a.s, 1.25a.λ, a.w, w).value <= 1e-12
end

@testset "group-lasso inputs" begin
  a = call(H.grouped_problem, 1, "core/group-lasso")
  @test a.groups == [collect(j:j+3) for j in 1:4:32]
  a32 = call(H.core_problem, a, Float32)
  @test a32.w_group isa Vector{Float32} && a32.w_group == Float32.(a.w_group) && iszero(a32.start)
  exact = call(H.exact_problem, a32)
  @test exact.w_group isa Vector{Float64} && Float32.(exact.w_group) == a32.w_group
  # The penalty a case builds has the precision of its data.
  for (T, p) in ((Float32, a32), (Float64, call(H.core_problem, a, Float64)))
    f, g = call(H.benchmark_model, p)
    @test g isa ProximalBase.GroupNormL2{T}
  end
  # The warm start is the independently certified solution at 1.25λ; some groups are nonzero
  # and some are zero.
  w = call(H.warm_start, a)
  @test call(H.group_certificate, a.X, a.y, a.s, 1.25a.λ, a.groups, a.w_group, w).value <= 1e-12
  nonzero = [any(!iszero, w[g]) for g in a.groups]
  @test any(nonzero) && !all(nonzero)
  warm = call(H.core_problem, a, Float64; warm = true)
  @test warm.start == w
  # The start of a case is an iterate with the groups of the problem, active where the start is nonzero.
  x = call(H.block_start, warm.start, a.groups)
  @test x isa ProximalBase.BlockIterate{Float64} && Vector(x) == w
  @test sort(collect(ProximalBase.activecoordinates(x))) == findall(nonzero)
end

@testset "two-column group-lasso inputs and existing hashes" begin
  pairs = [call(H.grouped_problem, rep, "core/group-lasso-m2"; group_size = 2) for rep in 1:2]
  baseline = map(1:2) do rep
    # Reconstruct the old fixture on this runtime. BLAS-dependent low bits of the response
    # and the independent warm start can differ across machines and Julia versions.
    draw = call(H.regression_problem, rep, "core/group-lasso"; n = 120, p = 32)
    groups = [collect(j:j+3) for j in 1:4:32]
    merge(draw, (; kind = :group, groups, w_group = fill(2.0, 8), α = 0.5))
  end
  for (a, old) in zip(pairs, baseline)
    @test a.key == "core/group-lasso-m2" && a.kind == :group
    @test size(a.X) == (120, 32) && a.X != old.X
    @test a.groups == [collect(j:j+1) for j in 1:2:32]
    @test a.w_group == fill(sqrt(2), 16)
  end
  for (id, variant) in zip(TWO_COLUMN_IDS, GROUP_VARIANTS)
    pair, four = spec(id), spec("cd/group-lasso/cd/$variant/call")
    T = endswith(variant, "f32") ? Float32 : Float64
    warm = startswith(variant, "warm-")
    hash(rep) = call(pair.make, rep).problem_hash
    @test hash(1) != hash(2)
    for rep in 1:2
      a = pairs[rep]
      p = call(H.core_problem, a, T; warm)
      expected = call(H.data_hash, p)
      old = call(H.core_problem, baseline[rep], T; warm)
      old_hash = call(H.data_hash, old)
      @test call(four.make, rep).problem_hash == old_hash
      @test hash(rep) == hash(rep) == expected != old_hash
      @test p.X == T.(a.X) && p.y == T.(a.y) && eltype(p.X) == eltype(p.y) == T
      @test p.s === T(a.s) && p.λ === T(a.λ)
      _, g = call(H.benchmark_model, p)
      @test g isa ProximalBase.GroupNormL2{T} && g.groups == a.groups
      @test g.λ0 === T(a.λ) && g.w == T.(a.w_group) && eltype(g.w) == T
      if warm
        w = call(H.warm_start, a)
        cert = call(H.group_certificate, a.X, a.y, a.s, 1.25a.λ, a.groups, a.w_group, w)
        @test cert.status == :ok && cert.measure == :relative_gap && cert.value <= 1e-12
        @test p.start == T.(w) && !iszero(p.start)
        @test call(H.data_hash, merge(p, (; start = zeros(T, 32)))) ==
              call(spec(replace(id, "warm-" => "")).make, rep).problem_hash
      else
        @test iszero(p.start)
      end
    end
  end
end

# One timed-style observation as the runner makes it: reset, call, certify.
function observe(state)
  state.reset!()
  output = state.call!()
  output, state.certify(output)
end

@testset "solvers, resets and certificates" begin
  for s in catalog()
    state = call(s.make, 1)
    output, cert = call(observe, state)
    # The minimizer aliases the case's iterate, which reset! overwrites: keep a snapshot.
    solution = copy(Array(output.minimizer))
    @test cert.status == :ok && isfinite(cert.value)
    status = call(H.certificate_status, cert, s.meta)
    if s.meta.solver == "cd" || s.meta.variant == "R"
      @test status == :ok
    else
      # PGD stops when the objective changes by less than one rounding unit, about sqrt(eps)
      # in the coefficients; where it ends relative to the targets depends on rounding (with
      # --check-bounds=yes the small Float64 case ends at 1.7e-8 instead of 1.0e-9).
      @test status in (:ok, :target_missed)
    end
    s.meta.variant == "R" && continue
    T = endswith(s.meta.variant, "f32") ? Float32 : Float64
    sparse = occursin("sparse", s.meta.variant)
    block = occursin("block", s.meta.variant)
    x = output.minimizer
    @test eltype(x) == T && (x isa ProximalBase.SparseIterate) == sparse &&
          (x isa ProximalBase.BlockIterate) == block && x isa (sparse || block ? Any : Vector{T})
    @test (s.meta.solver == "cd" ? ProximalSolvers.CDResults : ProximalSolvers.OptimizationResults) == typeof(output).name.wrapper
    # The certificate reads only the returned point: a copy certifies identically, and the
    # start is not a solution.
    @test state.certify((; minimizer = copy(Array(x)))).value == cert.value
    state.reset!()
    start = copy(Array(x))
    @test call(H.certificate_status, state.certify((; minimizer = start)), s.meta) == :target_missed
    # Reset restores the start exactly (for a SparseIterate, its active set too), and a
    # repeated call returns the same point.
    if sparse
      @test ProximalBase.nactive(x) == count(!iszero, start)
      @test sort(collect(ProximalBase.activecoordinates(x))) == findall(!iszero, start)
    elseif block
      two_columns = s.meta.problem == "group-lasso-m2"
      a = call(H.grouped_problem, 1, "core/$(s.meta.problem)"; group_size = two_columns ? 2 : 4)
      p = call(H.core_problem, a, T; warm = startswith(s.meta.variant, "warm-"))
      nonzero = findall(g -> any(!iszero, p.start[g]), p.groups)
      @test start == p.start
      @test sort(collect(ProximalBase.activecoordinates(x))) == nonzero
      @test x isa ProximalBase.BlockIterate{T}
      @test [ProximalBase.blockindices(x, k) for k in 1:ProximalBase.ncoordinates(x)] == p.groups
      @test all(isfinite, solution) && isfinite(output.minimum)
      if two_columns
        # Run the solver's first full sweep on the reset inputs with its model visible.
        # A group must acquire curvature, and the general Gram route would fill the buffers.
        f, g = call(H.benchmark_model, p)
        work = copy(x)
        model = ProximalSolvers.cdmodel(f, work)
        ProximalSolvers.initialize!(model, work)
        ProximalSolvers._prepare!(model, g, work)
        method = call(H.core_method, s.meta.solver, T)
        st = ProximalSolvers._CDState(T, work, method)
        ProximalSolvers._pass!(work, model, g, st, true, false)
        @test any(ℓ -> isfinite(ℓ) && ℓ > 0, model.ℓ)
        @test isempty(model.colbuf) && isempty(model.grambuf)
      end
    end
    again, replay_cert = call(observe, state)
    @test Array(again.minimizer) == solution
    block && @test replay_cert.value == cert.value && replay_cert.status == cert.status
  end
  # Certificates: the Float64 reference solution, its Float32 rounding, and a perturbation.
  a = call(H.regression_problem, 1, "core/lasso")
  ref = zeros(size(a.X, 2))
  ProximalSolvers.solve!(ref, a.s * ProximalBase.LeastSquaresLoss(a.y, a.X), ProximalBase.NormL1(a.λ),
                         ProximalSolvers.CDSolver(order = :cyclic, tol = 1e-14))
  @test call(H.certify, a, ref).value < 1e-13
  a32 = call(H.exact_problem, call(H.core_problem, a, Float32))
  @test 0 < call(H.certify, a32, Float64.(Float32.(ref))).value < 1e-6
  @test call(H.certify, a, ref .+ 1e-3).value > 1e-6
end

# The weighted-lasso cases (#331): the requirements, the penalty a case builds (weights in the type of the data) and
# the certificate of each solve (the relative gap of the problem as received, with positive weights).
@testset "weighted-lasso cases" begin
  @test all(c -> c in H.CAPABILITIES, ("cd:weighted_l1", "random-cd:weighted_l1", "pg:weighted_l1", "apg:weighted_l1"))
  @test spec("cd/lasso-weighted/cd/sparse-f32/call").requires == ["cd", "cd:lasso", "cd:weighted_l1", "cd:float32", "cd:sparse_iterate"]
  @test spec("gradient/lasso-weighted/apg/acc-dense-f64/call").requires == ["apg", "apg:lasso", "apg:weighted_l1"]
  # the historical weighted case still needs gap stopping and a workspace
  @test call(H.missing_requirements, spec_deferred("cd/weighted-lasso/cd/tight/call")) ==
        ["CDSolver: duality-gap stopping (gaptol > 0)"]
  a = call(H.weighted_problem, 1, "core/lasso-weighted")
  @test all(>(0), a.w) && !all(isone, a.w) && length(a.w) == size(a.X, 2)
  for T in (Float32, Float64)
    f, g = call(H.benchmark_model, call(H.core_problem, a, T))
    @test g isa ProximalBase.NormL1{T, Vector{T}} && g.w == T.(a.w)
  end
  ids = filter(id -> occursin("lasso-weighted", id), [s.meta.id for s in catalog("extended")])
  for s in catalog("extended")
    s.meta.id in ids || continue
    output, cert = call(observe, call(s.make, 1))
    @test cert.status == :ok && isfinite(cert.value)
    # CD and the accuracy settings of PGD and APG reach the target
    @test call(H.certificate_status, cert, s.meta) == :ok
    @test all(isfinite, Array(output.minimizer))
  end
end

@testset "source identity checks" begin
  root = dirname(@__DIR__)
  base = call(H.proximalbase_identity)
  pin = call(H.checkout_base_pin, root)
  refused(args...) = @test_throws ErrorException call(H.check_proximalbase, args...)
  accepted(args...) = @test call(H.check_proximalbase, args...) === nothing
  @test base.slug_matches
  if CANARY
    @test (base.source, base.url, base.rev, base.tree) == ("git", PB_URL, CANARY_REV, CANARY_TREE)
    @test (pin.source, pin.url, pin.rev, pin.trees) == ("git", PB_URL, CANARY_REV, [CANARY_TREE])
    accepted(base, CANARY_REV, pin)
  else
    @test (base.source, base.url, base.rev) == ("registry", "", "")
    @test pin == (; source = "registry", url = "", rev = "", version = PB_VERSION, trees = [PB_TREE])
    # Julia 1.10 uses the recorded release; later versions may resolve another 0.6 patch, which a
    # formal run accepts only by its tree.
    loaded = pkgversion(ProximalBase)
    @test v"0.6.0" <= loaded < v"0.7.0-"
    @test (loaded == VersionNumber(PB_VERSION)) == (base.tree == PB_TREE)
    VERSION < v"1.11" && @test base.tree == PB_TREE
    base.tree == PB_TREE ? accepted(base, "", pin) : refused(base, "", pin)
    accepted(base, "", pin, base.tree)
    refused(base, OLD_REV, pin)   # PS_EXPECTED_PROXIMALBASE_REV needs a Git source
  end
  @test_throws ErrorException call(H.check_package_revision, root, "0"^40)

  # A checkout that records a registered release: only the registry entry with the recorded tree, or
  # with the tree a campaign names, is accepted.
  registry = (; root = "", source = "registry", url = "", rev = "", tree = PB_TREE, version = PB_VERSION,
                loaded_version = PB_VERSION, manifest = "", slug_matches = true)
  git = merge(registry, (; source = "git", url = PB_URL, rev = OLD_REV, tree = OLD_TREE))
  release = (; source = "registry", url = "", rev = "", version = PB_VERSION, trees = [PB_TREE])
  accepted(registry, "", release)
  accepted(registry, "", release, PB_TREE)
  refused(registry, "", release, OLD_TREE)
  refused(registry, "", release, PB_TREE[1:12])
  refused(merge(registry, (; tree = OLD_TREE)), "", release)
  later = merge(registry, (; tree = OLD_TREE, version = "0.6.1", loaded_version = "0.6.1"))
  refused(later, "", release)
  accepted(later, "", release, OLD_TREE)
  # a version that is not the tree's, not the loaded package's or not a release
  refused(merge(registry, (; version = "0.6.91")), "", release)
  refused(merge(registry, (; version = "0.6.91", loaded_version = "0.6.91")), "", release)
  refused(merge(later, (; version = "0.6.2")), "", release, OLD_TREE)
  refused(merge(later, (; version = "0.6.0-DEV", loaded_version = "0.6.0-DEV")), "", release, OLD_TREE)
  refused(merge(registry, (; slug_matches = false)), "", release)
  refused(merge(registry, (; source = "path", tree = "")), "", release)
  refused(git, "", release)
  refused(merge(git, (; tree = PB_TREE)), "", release)   # the same tree from Git
  refused(git, "", release, OLD_TREE)

  # A checkout with a Git source (the historical ones and a canary): exactly that URL, commit and tree.
  source = (; source = "git", url = PB_URL, rev = OLD_REV, version = "", trees = [OLD_TREE])
  accepted(git, "", source)
  accepted(git, OLD_REV, source)
  refused(git, "0"^40, source)
  refused(git, "", source, OLD_TREE)
  refused(merge(git, (; rev = "master")), "")
  refused(merge(git, (; slug_matches = false)), "")
  other = merge(git, (; rev = "eb74a914d779371a02e4a6637eaa724aeb66fdf5",
                        tree = "d1da2065a3895cb90aa5d0dd1a008c482602bd00"))
  accepted(other, "")          # no pin: historical modes
  accepted(registry, "")
  refused(registry, "", nothing, PB_TREE)
  refused(other, "", source)
  refused(merge(git, (; url = "https://example.org/ProximalBase.jl")), "", source)
  refused(merge(git, (; source = "path", rev = "", url = "")), "", source)
  refused(registry, "", source)
  refused(git, "", merge(source, (; trees = ["0"^40])))
  refused(git, "", merge(source, (; rev = "master")))

  # The files of the loaded package, against its tree.
  @test call(H.check_loaded_tree, base.root, base.tree) === nothing
  mktempdir() do dir
    copy = cp(base.root, joinpath(dir, "ProximalBase"))
    file = joinpath(copy, "src", "ProximalBase.jl")
    chmod(file, 0o644)
    open(io -> println(io, "# edited"), file, "a")
    @test_throws ErrorException call(H.check_loaded_tree, copy, base.tree)
  end

  # What a checkout pins, from its files.
  mktempdir() do dir
    project(text) = write(joinpath(dir, "Project.toml"), "name = \"ProximalSolvers\"\n" * text)
    manifest(text) = write(joinpath(dir, "Manifest-v1.10.toml"), "[[deps.ProximalBase]]\n" * text)
    compat(v) = project("[compat]\nProximalBase = \"$v\"\n")
    historical() = for text in ("", "[compat]\nProximalBase = \"0.5.3\"\n",
                                "[compat]\nProximalBase = \"0.6, 0.5\"\n")
      project(text)
      @test call(H.checkout_base_pin, dir) === nothing
    end
    historical()
    compat("0.6")
    @test_throws ErrorException call(H.checkout_base_pin, dir)   # a 0.6 checkout must record its release
    manifest("version = \"$PB_VERSION\"\ngit-tree-sha1 = \"$PB_TREE\"\n")
    @test call(H.checkout_base_pin, dir) == release
    historical()                                                 # also with a local manifest
    compat("0.6")
    manifest("path = \"../ProximalBase.jl\"\nversion = \"$PB_VERSION\"\n")
    @test_throws ErrorException call(H.checkout_base_pin, dir)
    manifest("version = \"0.6.0-DEV\"\ngit-tree-sha1 = \"$OLD_TREE\"\nrepo-url = \"$PB_URL\"\nrepo-rev = \"$OLD_REV\"\n")
    project("[sources]\nProximalBase = {url = \"$PB_URL\", rev = \"$OLD_REV\"}\n")
    @test call(H.checkout_base_pin, dir) == source
  end
  # The historical environment template is unchanged (Stage 2A verification reads it).
  @test occursin("ProximalBase = \"0.5\"", read(joinpath(BENCHMARK, "Project.toml"), String))
end

# benchmark/setup.jl `pinned`: what it takes from a checkout and what it requires of the new manifest.
@testset "pinned setup" begin
  S = Module(:BenchmarkSetup)
  added = !("@stdlib" in LOAD_PATH)
  added && push!(LOAD_PATH, "@stdlib")
  try
    Base.include(S, joinpath(BENCHMARK, "setup.jl"))
  finally
    added && filter!(!=("@stdlib"), LOAD_PATH)
  end
  entry(lines...) = "[[deps.ProximalBase]]\n" * join(lines, '\n') * "\n"
  registered = ("version = \"$PB_VERSION\"", "git-tree-sha1 = \"$PB_TREE\"")
  mktempdir() do dir
    committed(lines...) = write(joinpath(dir, "Manifest-v1.10.toml"), entry(lines...))
    created(lines...) = write(joinpath(dir, "Manifest.toml"), entry(lines...))
    pinned(package = Dict()) = call(S.pinned_base, package, dir)
    check() = call(S.check_registered_manifest, dir, VersionNumber(PB_VERSION), PB_TREE)
    @test_throws ErrorException pinned()                    # no manifest
    committed(registered...)
    @test pinned() == (; url = "", rev = "", version = VersionNumber(PB_VERSION), tree = PB_TREE)
    committed(registered..., "repo-rev = \"$OLD_REV\"")
    @test_throws ErrorException pinned()
    committed(registered[1])
    @test_throws ErrorException pinned()
    git(rev) = Dict("sources" => Dict("ProximalBase" => Dict("url" => PB_URL, "rev" => rev)))
    @test pinned(git(OLD_REV)) == (; url = PB_URL, rev = OLD_REV, version = nothing, tree = "")
    @test_throws ErrorException pinned(git("master"))
    @test_throws ErrorException check()
    created(registered...)
    @test check() == PB_TREE
    for lines in ((registered..., "repo-rev = \"$OLD_REV\""), ("version = \"0.6.1\"", registered[2]),
                  (registered[1], "git-tree-sha1 = \"$OLD_TREE\""), (registered..., "path = \"x\""))
      created(lines...)
      @test_throws ErrorException check()
    end
  end
end

@testset "entry points refuse an unpinned ProximalBase" begin
  # The test environment with its ProximalBase entry switched to a moving branch: run.jl and
  # local.jl (fresh processes, the real entry points) must both stop with exit 3 before any
  # case runs. The loaded code is unchanged, only the manifest identity differs.
  project = Base.active_project()
  manifest = Base.project_file_manifest_path(project)
  mktempdir() do dir
    cp(project, joinpath(dir, "Project.toml"))
    text = read(manifest, String)
    tree = "git-tree-sha1 = \"$(call(H.proximalbase_identity).tree)\""
    # on a registry entry, the revision alone makes the source a Git one
    before, after = CANARY ? ("repo-rev = \"$CANARY_REV\"", "repo-rev = \"master\"") :
      (tree, "$tree\nrepo-rev = \"master\"")
    @test count(before, text) == 1
    write(joinpath(dir, basename(manifest)), replace(text, before => after))
    for name in readdir(dirname(manifest))   # other manifests or preferences of the environment
      name in (basename(manifest), "Project.toml") || cp(joinpath(dirname(manifest), name), joinpath(dir, name))
    end
    load_path = join(["@", "@stdlib"], Sys.iswindows() ? ';' : ':')   # the separator of JULIA_LOAD_PATH
    env = ("JULIA_LOAD_PATH" => load_path, "JULIA_PROJECT" => dir, "JULIA_NUM_THREADS" => "1",
           "PS_OUTPUT" => joinpath(dir, "records"))
    julia = `$(Base.julia_cmd()) --startup-file=no`
    for script in (`$(joinpath(BENCHMARK, "run.jl"))`,
                   `$(joinpath(BENCHMARK, "local.jl")) cd/lasso/cd/dense-f64/call --samples 1 --min 1`)
      out = IOBuffer()
      process = run(pipeline(ignorestatus(addenv(`$julia $script`, env...)); stdout = out, stderr = out))
      text = String(take!(out))
      @test process.exitcode == 3
      @test occursin("moving revision \"master\"", text)
    end
    @test !isdir(joinpath(dir, "records"))
  end
end

function python311()
  for exe in ("python3", "python")
    path = Sys.which(exe)
    path === nothing && continue
    ok = success(pipeline(`$path -c "import sys; assert sys.version_info >= (3, 11)"`; stderr = devnull))
    ok && return path
  end
  nothing
end

@testset "formal records" begin
  mktempdir() do dir
    out = joinpath(dir, "records")
    ids = vcat(["cd/lasso/cd/dense-f64/call", "cd/lasso/cd/sparse-f32/call",
                "gradient/lasso/pg/dense-f64/call", "gradient/lasso/pg/dense-f32/call"], TWO_COLUMN_IDS)
    selected = join(ids, ',')
    # The resolved source by its commit or tree, which can be a later 0.6 patch than the recorded release.
    base = call(H.proximalbase_identity)
    expected = ("PS_EXPECTED_PROXIMALBASE_REV" => CANARY ? CANARY_REV : nothing,
                "PS_EXPECTED_PROXIMALBASE_TREE" => CANARY ? nothing : base.tree)
    for id in TWO_COLUMN_IDS
      listing = joinpath(dir, "listing")
      withenv("PS_OUTPUT" => out, "PS_CASES" => id, "PS_LIST" => "true", expected...) do
        @test redirect_stdio(() -> call(H.main); stdout = listing) == 0
      end
      @test first(split(only(readlines(listing)), '\t')) == id
    end
    threads = LinearAlgebra.BLAS.get_num_threads()
    code = try
      withenv("PS_OUTPUT" => out, "PS_CASES" => selected, "PS_SAMPLES" => "5", "PS_SECONDS" => "0.001",
              "PS_LIST" => nothing, expected...) do
        redirect_stdio(() -> call(H.main); stdout = devnull, stderr = devnull)
      end
    finally
      LinearAlgebra.BLAS.set_num_threads(threads)
    end
    # Exit 2: complete records with a non-ok case (PGD in Float32 misses its target).
    @test code in (0, 2)
    metafile = only(filter(endswith("-metadata.toml"), readdir(out; join = true)))
    meta = H.TOML.parsefile(metafile)
    @test meta["finished"] && meta["cases"] == length(ids) && meta["proximalbase_rev"] == CANARY_REV
    @test meta["proximalbase_tree_sha1"] == base.tree
    @test meta["proximalbase_source"] == (CANARY ? "git" : "registry") && meta["case_filter"] == selected
    @test meta["harness_hash"] == call(H.fingerprint, BENCHMARK,
      [joinpath(BENCHMARK, f) for f in ("problems.jl", "certificates.jl", "cases.jl", "run.jl")])
    python = python311()
    if python === nothing
      # CI has Python 3.11 or later; a local run without it says so instead of passing.
      get(ENV, "CI", "") == "true" ? @test(python !== nothing) : @test_skip "validate.py needs Python 3.11"
    else
      report = joinpath(dir, "validation.json")
      validate = `$python -B $(joinpath(BENCHMARK, "validate.py")) $out $report`
      if meta["proximalsolvers_sha"] == "unavailable"
        # The record has no Git identity for the package when `git rev-parse HEAD` fails at the loaded
        # package root (a copy without `.git`, no Git executable, a safe.directory refusal), and the
        # validator then rejects it at its first provenance check. The rejection is asserted exactly, so
        # a different validator issue still fails. Only the acceptance assertion is skipped outside CI;
        # with CI=true the test fails instead.
        prefix = chopsuffix(basename(metafile), "-metadata.toml")
        expected = "$prefix: malformed provenance hash: proximalsolvers_sha"
        # A plain command run with explicit stdio returns the Process itself (a pipeline would not).
        @test run(ignorestatus(validate), stdin, devnull, stderr).exitcode == 2
        check = "import json, sys; issues = json.load(open(sys.argv[1]))['issues']; " *
                "sys.exit(0 if issues == [sys.argv[2]] else 1)"
        issues_match = success(pipeline(`$python -I -c $check $report $expected`; stderr = devnull))
        @test issues_match
        issues_match || println(stderr, "validate.py issues: ", read(report, String))
        if get(ENV, "CI", "") == "true"
          @test meta["proximalsolvers_sha"] != "unavailable"
        else
          @test_skip "validate.py acceptance needs a Git identity for ProximalSolvers (git rev-parse HEAD failed)"
        end
      else
        @test success(pipeline(validate; stdout = devnull))
      end
    end
  end
end

end

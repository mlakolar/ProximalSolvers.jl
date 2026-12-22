using Test

const CHECKER = joinpath(@__DIR__, "check_local_pb_pin.jl")
const PIN = "405780632bb5f4f5cfbb2193798c96945db602cf"
const OLD = "c123d56ba1948e36a8fdbf183a9eea396a16e0d5"
const URL = "https://github.com/mlakolar/ProximalBase.jl"
const UUID = "0a755509-c5b1-5d6f-9b24-59bcda3c37a3"
const VERSIONED = "Manifest-v$(VERSION.major).$(VERSION.minor).toml"
const PROJECT = """
    [deps]
    ProximalBase = "$UUID"

    [sources]
    ProximalBase = {rev = "$PIN", url = "$URL"}
    """
# The committed project: a registered release, no source override.
const REGISTERED = """
    [deps]
    ProximalBase = "$UUID"

    [compat]
    ProximalBase = "0.6"
    """
const TREE = "f780890ef6213e143f0f8a3c180cce808f8bc9b1"
const HEADER = "manifest_format = \"2.0\"\n\n"
const HEADER_V21 = "manifest_format = \"2.1\"\n\n"
const PB = "[[deps.ProximalBase]]\nuuid = \"$UUID\"\n"

git_source(rev) = PB * """
    repo-rev = "$rev"
    repo-url = "$URL"
    git-tree-sha1 = "1b6dab757300df2569e65bb09ec39e16b37ddc4f"
    """

release(version; tree=TREE) = PB * """
    version = "$version"
    git-tree-sha1 = "$tree"
    """

# A registry in `depot` with the given versions of ProximalBase, all with the tree TREE.
function write_registry(depot, versions)
    package = mkpath(joinpath(depot, "registries", "Fixture", "P", "ProximalBase"))
    write(joinpath(depot, "registries", "Fixture", "Registry.toml"), """
        name = "Fixture"
        uuid = "11111111-1111-1111-1111-111111111111"
        repo = "https://example.invalid/Fixture.git"

        [packages]
        $UUID = { name = "ProximalBase", path = "P/ProximalBase" }
        """)
    write(joinpath(package, "Package.toml"), "name = \"ProximalBase\"\nuuid = \"$UUID\"\nrepo = \"$URL\"\n")
    write(joinpath(package, "Versions.toml"),
          join("[\"$version\"]\ngit-tree-sha1 = \"$TREE\"\n" for version in versions))
end

function fixture(args...; project=PROJECT, ordinary=nothing, versioned=nothing,
                 track_versioned=false, alternate_index=false, extra=Dict{String,String}(), registered=())
    return mktempdir() do tmp
        dir = mkdir(joinpath(tmp, "checkout"))
        files = Dict("Project.toml" => project,
                     ".gitignore" => "/Manifest*.toml\n!/$VERSIONED\n")
        ordinary === nothing || (files["Manifest.toml"] = ordinary)
        versioned === nothing || (files[VERSIONED] = versioned)
        merge!(files, extra)
        for (name, content) in files
            write(joinpath(dir, name), content)
        end

        # Use a private depot and exclude user Git configuration and repository overrides.
        config = joinpath(tmp, "empty.gitconfig")
        write(config, "")
        # The trailing separator adds Julia's bundled depot, for the compiled Pkg.
        depot = mkdir(joinpath(tmp, "depot"))
        isempty(registered) || write_registry(depot, registered)
        env = ("PATH" => ENV["PATH"], "HOME" => tmp, "JULIA_DEPOT_PATH" => depot * (Sys.iswindows() ? ";" : ":"),
               "GIT_CONFIG_GLOBAL" => config, "GIT_CONFIG_NOSYSTEM" => "1")
        run(setenv(`git init -q --template= $dir`, env))
        if track_versioned
            run(setenv(`git -C $dir add -- $VERSIONED`, env))
        end
        alternate_index && (env = (env..., "GIT_INDEX_FILE" => joinpath(tmp, "alternate-index")))
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=@stdlib $CHECKER $args`
        out = IOBuffer()
        process = run(pipeline(ignorestatus(setenv(Cmd(cmd; dir), env)); stdout=out, stderr=out))

        @test Set(readdir(dir)) == union(keys(files), [".git"])
        @test all(read(joinpath(dir, name), String) == content for (name, content) in files)
        @test readdir(depot) == (isempty(registered) ? [] : ["registries"])
        return process.exitcode, String(take!(out))
    end
end

function expect(status, code, args...; kwargs...)
    result, output = fixture(args...; kwargs...)
    @test result == code
    @test occursin("\n$status — ", output)
    return output
end

@testset "Local ProximalBase preflight: registered release" begin
    check(status, code, manifest; project=REGISTERED, registered=("0.6.0", "0.6.3"), kwargs...) =
        expect(status, code, "--strict"; project, ordinary=HEADER * manifest, registered, kwargs...)
    expect("MISSING", 0, "--strict"; project=REGISTERED)
    output = check("MATCH", 0, release("0.6.0"))
    @test occursin("compat \"0.6\"", output) && occursin("0.6.0, tree $TREE", output)
    expect("MATCH", 0, "--strict"; project=REGISTERED, ordinary=HEADER_V21 * release("0.6.0"),
           registered=("0.6.0",))
    check("MATCH", 0, release("0.6.3"))   # a later patch release
    check("UNVERIFIABLE", 1, release("0.6.3"; tree="1"^40))
    check("UNVERIFIABLE", 1, release("0.6.91"))              # not registered
    check("UNVERIFIABLE", 1, release("0.6.0"); registered=())
    check("MATCH", 0, release("0.6.3"); project=replace(REGISTERED, "0.6" => "0.6.2"))
    check("STALE", 1, release("0.6.1"); project=replace(REGISTERED, "0.6" => "0.6.2"))
    for version in ("0.5.4", "0.6.0-DEV", "0.6.0+1", "0.7.0-DEV", "0.7.0", "1.6.0")
        check("STALE", 1, release(version))
    end

    # A manifest left from the time of the Git pin, and a local path.
    stale = check("STALE", 1, git_source(PIN) * "version = \"0.6.0\"\n")
    @test occursin("from Git", stale) && occursin("Pkg.instantiate()", stale)
    path = HEADER * PB * "path = \"../ProximalBase.jl\"\n"
    expect("PATH / DEV WORKSPACE", 1, "--strict"; project=REGISTERED, ordinary=path)
    expect("PATH / DEV WORKSPACE", 0, "--strict", "--allow-path"; project=REGISTERED, ordinary=path)

    check("UNVERIFIABLE", 1, PB * "version = \"0.6.0\"\n")
    check("UNVERIFIABLE", 1, PB * "git-tree-sha1 = \"$TREE\"\n")
    check("UNVERIFIABLE", 1, release("0.6.0"; tree=TREE[1:12]))
    check("UNVERIFIABLE", 1, release("0.6.0") * release("0.6.0"))
    check("UNVERIFIABLE", 1, release("0.6.0") * "entryfile = \"x\"\n")
    check("UNVERIFIABLE", 1, release("0.6.0"); project=replace(REGISTERED, "0.6" => "0.6, 0.7"))
    check("UNVERIFIABLE", 1, release("0.6.0"); project=replace(REGISTERED, "[compat]" => "[other]"))

    # The committed baseline names the tree of its version.
    if VERSIONED != "Manifest-v1.10.toml"
        baseline = Dict("Manifest-v1.10.toml" => HEADER * release("0.6.0"))
        check("MATCH", 0, release("0.6.0"); extra=baseline, registered=())
        check("MATCH", 0, release("0.6.3"); extra=baseline)
        check("UNVERIFIABLE", 1, release("0.6.3"; tree="1"^40); extra=baseline)
        check("UNVERIFIABLE", 1, release("0.6.0"; tree="1"^40); extra=baseline)
    end
    state = VERSIONED == "Manifest-v1.10.toml" ? "MISSING" : "MATCH"
    expect(state, 0, "--strict"; project=REGISTERED, versioned=HEADER * release("0.6.0"), track_versioned=true,
           registered=("0.6.0",))
    tracked = expect("STALE", 1, "--strict"; project=REGISTERED, versioned=HEADER * git_source(PIN), track_versioned=true)
    @test occursin("$VERSIONED [tracked]", tracked) && !occursin("Back up the manifest", tracked)
end

# A Git or path source in Project.toml, as in a canary checkout or a development workspace.
@testset "Local ProximalBase preflight: declared source" begin
    matching = HEADER * git_source(PIN)
    stale = HEADER * git_source(OLD)
    path = HEADER * PB * "path = \"../ProximalBase.jl\"\n"

    expect("MISSING", 0, "--strict")
    match_output = expect("MATCH", 0, "--strict"; ordinary=matching)
    @test occursin(PIN, match_output) && occursin("[Git-ignored]", match_output)
    expect("MATCH", 0, "--strict"; ordinary=HEADER_V21 * git_source(PIN))
    expect("STALE", 1, "--strict"; ordinary=HEADER_V21 * git_source(OLD))

    stale_output = expect("STALE", 0; ordinary=stale)
    @test occursin(PIN, stale_output) && occursin(OLD, stale_output)
    @test occursin("Manifest.toml [Git-ignored]", stale_output)
    @test occursin("outside the repository", stale_output)
    @test occursin("Pkg.instantiate()", stale_output)
    @test occursin("using ProximalBase, ProximalSolvers", stale_output)
    expect("STALE", 1, "--strict"; ordinary=stale)

    expect("PATH / DEV WORKSPACE", 0; ordinary=path)
    expect("PATH / DEV WORKSPACE", 1, "--strict"; ordinary=path)
    expect("PATH / DEV WORKSPACE", 0, "--strict", "--allow-path"; ordinary=path)
    dev_project = replace(PROJECT, "{rev = \"$PIN\", url = \"$URL\"}" => "{path = \"../ProximalBase.jl\"}")
    expect("PATH / DEV WORKSPACE", 0, "--strict", "--allow-path"; project=dev_project, ordinary=path)
    expect("PATH / DEV WORKSPACE", 0, "--strict", "--allow-path";
           project=dev_project, ordinary=replace(path, "../ProximalBase.jl" => "../ProximalBase.jl/"))
    expect("UNVERIFIABLE", 1, "--strict", "--allow-path"; project=dev_project, ordinary=matching)
    expect("UNVERIFIABLE", 1, "--strict", "--allow-path"; ordinary=HEADER * PB * "path = 42\n")
    expect("UNVERIFIABLE", 1, "--strict", "--allow-path";
           ordinary=HEADER * PB * "path = \"../ProximalBase.jl\\u0000\"\n")

    expect("UNVERIFIABLE", 0; ordinary="[[deps.ProximalBase\n")
    expect("UNVERIFIABLE", 1, "--strict"; ordinary=HEADER * git_source(PIN) * git_source(PIN))
    expect("UNVERIFIABLE", 1, "--strict"; ordinary=HEADER * PB)
    expect("UNVERIFIABLE", 1, "--strict"; ordinary=replace(stale, "repo-url = \"$URL\"\n" => ""))
    expect("UNVERIFIABLE", 1, "--strict"; ordinary=replace(matching, PIN => PIN * "\\n"))
    expect("UNVERIFIABLE", 1, "--strict"; ordinary=matching * "entryfile = 42\n")
    bogus_v1 = replace(matching, "2.0" => "1.0", "deps.ProximalBase" => "ProximalBase")
    expect("UNVERIFIABLE", 1, "--strict"; ordinary=bogus_v1 * "\n" * git_source(OLD))
    expect("UNVERIFIABLE", 1, "--strict"; project=replace(PROJECT, "rev = \"$PIN\", " => ""),
           ordinary=matching)

    expect("STALE", 1, "--strict"; ordinary=matching, versioned=stale)
    state = VERSIONED == "Manifest-v1.10.toml" ? "MISSING" : "MATCH"
    baseline = expect(state, 0, "--strict"; ordinary=stale, versioned=matching, track_versioned=true)
    @test occursin("$VERSIONED [tracked]", baseline)
    tracked = expect("STALE", 1, "--strict"; versioned=stale, track_versioned=true, alternate_index=true)
    @test occursin("$VERSIONED [tracked]", tracked)
    @test !occursin("Back up the manifest", tracked)
end

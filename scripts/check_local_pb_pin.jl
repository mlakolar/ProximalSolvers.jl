# Where the manifest that this Julia version selects takes ProximalBase from. The project declares a
# registered release through [compat]; a [sources] entry for ProximalBase (a full Git revision or a
# path) is a deliberate local override, checked against the manifest as declared.
const FULL_SHA = r"\A[0-9a-f]{40}\z"
full_sha(value) = value isa String && occursin(FULL_SHA, value)
nonempty_string(value) = value isa String && !isempty(strip(value))
valid_path(value) = nonempty_string(value) && !occursin('\0', value)
lookup(table, key) = table isa AbstractDict ? get(table, key, nothing) : nothing

# The releases that a compat entry "MAJOR.MINOR" or "MAJOR.MINOR.PATCH" admits, as (lower, upper), or
# nothing for another form. Loading Pkg for its parser could write precompile caches.
function compat_range(value)
    parts = value isa String ? match(r"\A(\d+)\.(\d+)(?:\.(\d+))?\z", value) : nothing
    parts === nothing && return nothing
    major, minor, patch = (something(tryparse(Int, something(part, "0")), -1) for part in parts.captures)
    (major, minor) == (0, 0) || min(major, minor, patch) < 0 ? nothing :
        (VersionNumber(major, minor, patch), major == 0 ? VersionNumber(0, minor + 1) : VersionNumber(major + 1))
end

release(value) = value isa String ? tryparse(VersionNumber, value) : nothing
stable(version) = version !== nothing && isempty(version.prerelease) && isempty(version.build)

function git_state(dir, file)
    git = Sys.which("git")
    git === nothing && return "Git state unknown"
    function code(args...)
        cmd = `$git --no-optional-locks -C $dir $args`
        cmd = addenv(cmd, "GIT_DIR" => nothing, "GIT_WORK_TREE" => nothing,
                     "GIT_COMMON_DIR" => nothing, "GIT_INDEX_FILE" => nothing)
        return run(pipeline(ignorestatus(cmd); stdout=devnull, stderr=devnull)).exitcode
    end
    file = "." * Base.Filesystem.path_separator * file
    listed = code("ls-files", "--error-unmatch", "--", file)
    listed == 0 && return "tracked"
    listed == 1 || return "Git state unknown"
    ignored = code("check-ignore", "-q", "--", file)
    ignored == 0 && return "Git-ignored"
    return ignored == 1 ? "untracked" : "Git state unknown"
end

function read_toml(file)
    try
        # Use the loader's built-in TOML parser to avoid writing precompile caches.
        return Base.parsed_toml(file)
    catch err
        err isa Base.TOML.ParserError || err isa SystemError || err isa Base.IOError || rethrow()
        return nothing
    end
end

function pb_entry(manifest, uuid)
    # Format 2 nests package entries under deps. Format 1 lists them at the top level.
    format = get(manifest, "manifest_format", nothing)
    format in (nothing, "2.0", "2.1") || return nothing
    table = format === nothing ? manifest : get(manifest, "deps", nothing)
    table isa AbstractDict || return nothing
    entries = get(table, "ProximalBase", nothing)
    entries isa Vector && length(entries) == 1 || return nothing
    entry = only(entries)
    lookup(entry, "uuid") == uuid || return nothing
    for (name, group) in table
        name == "ProximalBase" && continue
        group isa Vector && any(other -> lookup(other, "uuid") == uuid, group) && return nothing
    end
    return entry
end

# The registry tree that the baseline manifest of the checkout records for `version`, or nothing.
function baseline_tree(dir, uuid, version)
    file = joinpath(dir, "Manifest-v1.10.toml")
    manifest = isfile(file) ? read_toml(file) : nothing
    entry = manifest isa AbstractDict ? pb_entry(manifest, uuid) : nothing
    entry === nothing || haskey(entry, "repo-rev") || release(lookup(entry, "version")) != version ?
        nothing : lookup(entry, "git-tree-sha1")
end

# The trees that the installed registries record for `version`; empty without a registry that has it.
# Pkg is loaded only here, for a release other than the baseline's.
function registry_trees(uuid, version)
    pkg = Base.require(Base.PkgId(Base.UUID("44cfe95a-1eb2-52ea-b672-e2afdf69b78f"), "Pkg"))
    return Base.invokelatest() do
        registry, trees = pkg.Registry, String[]
        for instance in registry.reachable_registries()
            haskey(instance, Base.UUID(uuid)) || continue
            package = instance[Base.UUID(uuid)]
            # Pkg takes the registry as a first argument from Julia 1.13 on.
            info = applicable(registry.registry_info, package) ? registry.registry_info(package) :
                   registry.registry_info(instance, package)
            haskey(info.version_info, version) && push!(trees, string(registry.treehash(info, version)))
        end
        trees
    end
end

function stale_advice(io, state)
    if state == "tracked"
        println(io, "  See the tracked manifest policy in CONTRIBUTING.md.")
        return
    end
    state == "Git state unknown" && println(io, "  Confirm the manifest is untracked before proceeding.")
    println(io, "  Back up the manifest shown above outside the repository. From the repository root,")
    println(io, "  substitute the same Julia binary or launcher and channel for julia in these commands:")
    println(io, "    julia --startup-file=no --project=. -e 'using Pkg; Pkg.instantiate()'")
    println(io, "  Rerun the checker, then smoke-test imports with that same Julia:")
    println(io, "    julia --startup-file=no --project=. -e 'using ProximalBase, ProximalSolvers'")
end

function check_local_pb_pin(io, dir)
    println(io, "ProximalBase local source check (Julia $VERSION)")
    finish(status, reason) = (println(io, status, " — ", reason); status)
    project = joinpath(dir, "Project.toml")
    println(io, "  Project: ", project)
    isfile(project) || return finish("UNVERIFIABLE", "Project.toml is missing.")
    isfile(joinpath(dir, "JuliaProject.toml")) &&
        return finish("UNVERIFIABLE", "JuliaProject.toml takes precedence over Project.toml.")

    parsed_project = read_toml(project)
    parsed_project isa AbstractDict ||
        return finish("UNVERIFIABLE", "Could not parse Project.toml.")
    source = lookup(lookup(parsed_project, "sources"), "ProximalBase")
    registered = source === nothing
    expected, url = lookup(source, "rev"), lookup(source, "url")
    full_sha(expected) && println(io, "  Expected revision: ", expected)
    uuid = lookup(lookup(parsed_project, "deps"), "ProximalBase")
    uuid isa String && tryparse(Base.UUID, uuid) !== nothing ||
        return finish("UNVERIFIABLE", "Project.toml has no valid ProximalBase dependency UUID.")
    project_path = lookup(source, "path")
    pinned = source isa AbstractDict && length(source) == 2 && full_sha(expected) && nonempty_string(url)
    path_source = source isa AbstractDict && length(source) == 1 && valid_path(project_path)
    registered || pinned || path_source ||
        return finish("UNVERIFIABLE", "Expected no ProximalBase source, a Git source with a full 40-character revision or an explicit path source.")
    compat = lookup(lookup(parsed_project, "compat"), "ProximalBase")
    range = compat_range(compat)
    if registered
        range === nothing &&
            return finish("UNVERIFIABLE", "Expected a ProximalBase compat entry of the form MAJOR.MINOR or MAJOR.MINOR.PATCH.")
        println(io, "  Expected: a registered release, compat ", repr(compat))
    end

    # Use Julia's loader to honor minor-specific precedence and workspace selection.
    manifest = try
        Base.project_file_manifest_path(project)
    catch err
        err isa InterruptException && rethrow()
        return finish("UNVERIFIABLE", "Julia could not select a manifest.")
    end
    if manifest === nothing
        println(io, "  Instantiate the project when a run needs its dependencies.")
        return finish("MISSING", "No local manifest for this Julia version.")
    end

    state = git_state(dir, relpath(manifest, dir))
    println(io, "  Manifest: ", manifest, " [", state, "]")
    ordinary = dirname(manifest) == dir && basename(manifest) in Base.manifest_names
    parsed_manifest = read_toml(manifest)
    parsed_manifest isa AbstractDict ||
        return finish("UNVERIFIABLE", "Could not parse the selected manifest.")
    entry = pb_entry(parsed_manifest, uuid)
    entry === nothing &&
        return finish("UNVERIFIABLE", "Expected exactly one ProximalBase entry with the project dependency UUID.")

    revision = lookup(entry, "repo-rev")
    revision isa String && println(io, "  Manifest revision: ", repr(revision))
    haskey(entry, "entryfile") &&
        return finish("UNVERIFIABLE", "The ProximalBase manifest entry overrides the package entry file.")

    if haskey(entry, "path")
        path = entry["path"]
        valid_path(path) && !any(key -> haskey(entry, key), ("repo-url", "repo-rev", "repo-subdir", "git-tree-sha1")) ||
            return finish("UNVERIFIABLE", "The ProximalBase path entry is malformed or has conflicting Git metadata.")
        if path_source && normpath(dir, project_path, "Project.toml") !=
                          normpath(dirname(manifest), path, "Project.toml")
            return finish("UNVERIFIABLE", "The ProximalBase path differs between Project.toml and the manifest.")
        end
        finish("PATH / DEV WORKSPACE", "ProximalBase uses the local path $(repr(path)).")
        println(io, "  For an intentional Pkg.develop workspace, use --strict --allow-path.")
        return "PATH / DEV WORKSPACE"
    end

    registered || pinned ||
        return finish("UNVERIFIABLE", "The manifest has no path entry but the project declares a ProximalBase path.")
    ordinary || return finish("UNVERIFIABLE", "The selected manifest is outside the ordinary local manifest names.")
    tracked_baseline = VERSION.major == 1 && VERSION.minor == 10 &&
        basename(manifest) == "Manifest-v1.10.toml" && state == "tracked"
    if registered
        if any(key -> haskey(entry, key), ("repo-url", "repo-rev", "repo-subdir"))
            finish("STALE", "The local manifest takes ProximalBase from Git, but the project uses a registered release.")
            stale_advice(io, state)
            return "STALE"
        end
        version, tree = release(lookup(entry, "version")), lookup(entry, "git-tree-sha1")
        version !== nothing && full_sha(tree) ||
            return finish("UNVERIFIABLE", "Expected a version and a registry tree hash for ProximalBase.")
        println(io, "  Manifest release: ", version, ", tree ", tree)
        if !stable(version) || !(first(range) <= version < last(range))
            finish("STALE", "ProximalBase $version is not a release that the project's compat admits.")
            stale_advice(io, state)
            return "STALE"
        end
        expected_tree = baseline_tree(dir, uuid, version)
        if expected_tree === nothing
            trees = registry_trees(uuid, version)
            isempty(trees) &&
                return finish("UNVERIFIABLE", "No installed registry has ProximalBase $version; update the registry.")
            tree in trees ||
                return finish("UNVERIFIABLE", "The registry records another tree for ProximalBase $version.")
        elseif expected_tree != tree
            return finish("UNVERIFIABLE", "Manifest-v1.10.toml records another tree for ProximalBase $version.")
        end
        tracked_baseline &&
            return finish("MISSING", "No local override is active. Julia 1.10 uses the tracked baseline.")
        return finish("MATCH", "ProximalBase is a registered release that the project's compat admits.")
    end
    get(entry, "repo-url", nothing) == url && full_sha(revision) &&
        full_sha(lookup(entry, "git-tree-sha1")) && !haskey(entry, "repo-subdir") ||
        return finish("UNVERIFIABLE", "Expected the project Git URL, a full revision and a tree hash for ProximalBase.")

    if revision == expected
        tracked_baseline &&
            return finish("MISSING", "No local override is active. Julia 1.10 uses the tracked baseline.")
        return finish("MATCH", "The local ProximalBase revision agrees with Project.toml.")
    end

    finish("STALE", "The local ProximalBase revision differs from Project.toml.")
    stale_advice(io, state)
    return "STALE"
end

function main(args)
    if any(arg -> arg != "--strict" && arg != "--allow-path", args)
        println(stderr, "Usage: check_local_pb_pin.jl [--strict] [--allow-path]")
        return 2
    end
    status = check_local_pb_pin(stdout, pwd())
    "--strict" in args || return 0
    status in ("MATCH", "MISSING") && return 0
    return status == "PATH / DEV WORKSPACE" && "--allow-path" in args ? 0 : 1
end

exit(main(ARGS))

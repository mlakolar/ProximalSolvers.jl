# Instantiate the package environment, or the environment directory given as an argument, from its
# project and manifest. ProximalBase comes from the General registry; another source is an error.
#
#   julia scripts/instantiate.jl [ENVIRONMENT]
#
# With --workspace, develop every workspace dependency from a sibling master checkout instead, and
# clone the missing ones. This is an explicit developer override: it changes the environment's manifest
# to local paths, and it fails when a sibling's version is outside [compat].
using Pkg
package_root = dirname(@__DIR__)
workspace = "--workspace" in ARGS
arguments = filter(!=("--workspace"), ARGS)
length(arguments) <= 1 && !any(startswith("-"), arguments) ||
    error("usage: julia scripts/instantiate.jl [--workspace] [ENVIRONMENT]")
environment = isempty(arguments) ? package_root : abspath(only(arguments))
Base.env_project_file(environment) isa AbstractString || error("no project file in $environment")

# A manifest from the time of the Git pin, or from --workspace, is kept by instantiate.
function check_registered(environment)
    for (_, info) in Pkg.dependencies()
        info.name == "ProximalBase" && !info.is_tracking_registry &&
            error("the manifest of $environment takes ProximalBase from $(something(info.git_source, info.source, "a local path")), " *
                  "not from the registry; move that manifest away and run this script again (CONTRIBUTING.md)")
    end
end

if workspace
    include(joinpath(@__DIR__, "master_dependencies.jl"))
    instantiate_master(environment; workspace=dirname(package_root), owner=package_root)
else
    Pkg.activate(environment)
    # Before the instantiation, so that a stale source is not downloaded.
    manifest = Base.project_file_manifest_path(Base.active_project())
    manifest === nothing || check_registered(environment)
    Pkg.instantiate()
    check_registered(environment)
end

# Instantiate the package environment, or the environment directory given as an argument, from its
# project and manifest. ProximalBase comes from the General registry.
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
if workspace
    include(joinpath(@__DIR__, "master_dependencies.jl"))
    instantiate_master(environment; workspace=dirname(package_root), owner=package_root)
else
    Pkg.activate(environment)
    Pkg.instantiate()
end

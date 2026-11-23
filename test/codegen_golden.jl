module TestCodegenGolden

using Automa
using Test

include(joinpath(@__DIR__, "golden", "corpus.jl"))
using .GoldenCorpus: snapshots, canonical

# Snapshots are recorded per Julia version.
const DIR = joinpath(@__DIR__, "golden", string(VERSION.major, ".", VERSION.minor))

if !isdir(DIR)
    @info "No golden codegen snapshots for Julia $(VERSION.major).$(VERSION.minor)"
else
@testset "Golden codegen snapshots" begin
    seen = Set{String}()
    for (name, ex) in snapshots()
        push!(seen, name)
        file = joinpath(DIR, name * ".txt")
        @test isfile(file)
        isfile(file) || continue
        same = canonical(ex) == read(file, String)
        same || @info "generated code differs from snapshot" name
        @test same
    end
    # No stale snapshots
    @test Set(f[1:end-4] for f in readdir(DIR) if endswith(f, ".txt")) == seen
end
end

end # module

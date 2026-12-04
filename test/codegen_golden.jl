module TestCodegenGolden

using Automa
using Test

include(joinpath(@__DIR__, "golden", "corpus.jl"))
using .GoldenCorpus: snapshots, canonical

@testset "Golden codegen snapshots" begin
    dir = joinpath(@__DIR__, "golden")
    seen = Set{String}()
    for (name, ex) in snapshots()
        push!(seen, name)
        file = joinpath(dir, name * ".txt")
        @test isfile(file)
        isfile(file) || continue
        same = canonical(ex) == read(file, String)
        same || @info "generated code differs from snapshot" name
        @test same
    end
    # No stale snapshots
    @test Set(f[1:end-4] for f in readdir(dir) if endswith(f, ".txt")) == seen
end

end # module

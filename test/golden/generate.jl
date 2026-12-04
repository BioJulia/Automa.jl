# Regenerate the golden code snapshots:
#
#     julia --project test/golden/generate.jl
#
# Only do this for an intended change of the generated code, and review the diff.

using Automa
include(joinpath(@__DIR__, "corpus.jl"))
using .GoldenCorpus: snapshots, canonical

for file in readdir(@__DIR__)
    endswith(file, ".txt") && rm(joinpath(@__DIR__, file))
end
const SNAPSHOTS = snapshots()
for (name, ex) in SNAPSHOTS
    write(joinpath(@__DIR__, name * ".txt"), canonical(ex))
end
println("wrote ", length(SNAPSHOTS), " snapshots to ", @__DIR__)

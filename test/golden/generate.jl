# Regenerate the golden code snapshots of this Julia version:
#
#     julia --project test/golden/generate.jl
#
# Only do this for an intended change of the generated code, and review the diff.

using Automa
include(joinpath(@__DIR__, "corpus.jl"))
using .GoldenCorpus: snapshots, canonical

const DIR = joinpath(@__DIR__, string(VERSION.major, ".", VERSION.minor))
mkpath(DIR)
for file in readdir(DIR)
    endswith(file, ".txt") && rm(joinpath(DIR, file))
end
const SNAPSHOTS = snapshots()
for (name, ex) in SNAPSHOTS
    write(joinpath(DIR, name * ".txt"), canonical(ex))
end
println("wrote ", length(SNAPSHOTS), " snapshots to ", DIR)

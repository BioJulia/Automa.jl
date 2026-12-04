# Run the benchmark suite locally, on this working tree or on git revisions.
#
#     julia --project=benchmark benchmark/run.jl                    # this working tree
#     julia --project=benchmark benchmark/run.jl --rev master       # one revision
#     julia --project=benchmark benchmark/run.jl --compare master   # master and this working tree
#     julia --project=benchmark benchmark/run.jl --compare a1b2c3 --rev HEAD --filter runtime/fasta
#
# Options:
#   --rev REV        Revision to benchmark ("." is the working tree; the default).
#   --compare BASE   Also benchmark BASE, and print each benchmark's ratio to it.
#   --filter STR     Only run benchmarks whose path contains STR.
#   --full           Larger inputs and longer runs (AUTOMA_BENCH_FULL=1).
#   --out DIR        Where to write results (default: benchmark/results).
#
# Each revision runs in its own process and environment, with the suite from this working tree, so every revision runs the same benchmarks.
# Revisions other than the working tree are checked out with `git worktree` in a temporary directory.

using Printf
using BenchmarkTools

const ROOT = dirname(@__DIR__)
const SCRIPT = joinpath(@__DIR__, "benchmarks.jl")

function parse_args(args)
    opts = Dict{String, Any}("rev" => ".", "compare" => nothing, "filter" => "",
                             "full" => false, "out" => joinpath(@__DIR__, "results"))
    i = 1
    while i ≤ length(args)
        a = args[i]
        if a == "--full"
            opts["full"] = true
        elseif startswith(a, "--") && i < length(args)
            opts[a[3:end]] = args[i += 1]
        else
            error("unknown argument $a")
        end
        i += 1
    end
    return opts
end

function checkout(rev)
    rev == "." && return ROOT, () -> nothing
    dir = mktempdir()
    run(`git -C $ROOT worktree add --detach --quiet $dir $rev`)
    return dir, () -> run(`git -C $ROOT worktree remove --force $dir`)
end

# Benchmark Automa at `rev` in a new process; return the path of its results.
function benchmark(rev, opts)
    path, cleanup = checkout(rev)
    out = joinpath(opts["out"], replace(rev == "." ? "worktree" : rev, r"[^A-Za-z0-9._-]" => "_") * ".json")
    mkpath(dirname(out))
    env = mktempdir()
    code = """
        using Pkg
        Pkg.activate($(repr(env)); io=devnull)
        Pkg.develop(path=$(repr(path)); io=devnull)
        Pkg.add(["BenchmarkTools", "StableRNGs", "TranscodingStreams"]; io=devnull)
        include($(repr(SCRIPT)))
        filter_str = $(repr(opts["filter"]))
        suite = SUITE
        if !isempty(filter_str)
            suite = BenchmarkGroup()
            for (k, b) in BenchmarkTools.leaves(SUITE)
                occursin(filter_str, join(k, "/")) || continue
                g = suite
                for kk in k[1:end-1]
                    g = haskey(g, kk) ? g[kk] : (g[kk] = BenchmarkGroup())
                end
                g[k[end]] = b
            end
        end
        tune!(suite)
        results = run(suite; verbose=true)
        BenchmarkTools.save($(repr(out)), results)
    """
    cmdenv = copy(ENV)
    opts["full"] && (cmdenv["AUTOMA_BENCH_FULL"] = "1")
    try
        @info "Benchmarking Automa at $(rev == "." ? "the working tree" : rev)"
        run(setenv(`$(Base.julia_cmd()) --startup-file=no -e $code`, cmdenv))
    finally
        cleanup()
    end
    return out
end

load(path) = BenchmarkTools.load(path)[1]

function report(results; base=nothing)
    BT = BenchmarkTools
    rows = sort!(collect(BT.leaves(results)); by=first)
    @printf("%-48s %12s %10s", "benchmark", "median", "allocs")
    base === nothing || @printf(" %12s %8s", "base", "ratio")
    println()
    for (k, trial) in rows
        m = BT.median(trial)
        @printf("%-48s %12s %10d", join(k, "/"), BT.prettytime(BT.time(m)), BT.allocs(m))
        if base !== nothing
            b = get(Dict(BT.leaves(base)), k, nothing)
            if b === nothing
                @printf(" %12s %8s", "-", "new")
            else
                bm = BT.median(b)
                ratio = BT.time(m) / BT.time(bm)
                flag = ratio > 1.05 ? " slower" : ratio < 0.95 ? " faster" : ""
                @printf(" %12s %8.3f%s", BT.prettytime(BT.time(bm)), ratio, flag)
            end
        end
        println()
    end
end

function main(args)
    opts = parse_args(args)
    head = load(benchmark(opts["rev"], opts))
    base = opts["compare"] === nothing ? nothing : load(benchmark(opts["compare"], opts))
    println()
    base === nothing || println("ratio = $(opts["rev"]) / $(opts["compare"]) (median time)\n")
    report(head; base=base)
end

main(ARGS)

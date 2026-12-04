# Automa benchmark suite
# ======================
#
# Defines `SUITE`, a `BenchmarkGroup` in the layout that BenchmarkTools, PkgBenchmark and AirspeedVelocity expect.
# Run it locally, against one or more revisions, with
#
#     julia --project=benchmark benchmark/run.jl                    # this working tree
#     julia --project=benchmark benchmark/run.jl --compare master   # master and this working tree
#
# CI runs it on every pull request, and by hand on any two revisions (.github/workflows/Benchmark.yml).
#
# Layout: SUITE[group][workload][strategy][input]
#   group     "runtime" (the generated code) or "codegen" (Automa generating it)
#   strategy  "table" or "goto"
#   input     the type of `data`
#
# Set `AUTOMA_BENCH_FULL=1` for larger inputs and longer runs than CI's.

using Automa
using BenchmarkTools
using StableRNGs: StableRNG
using TranscodingStreams: NoopStream

const FULL = get(ENV, "AUTOMA_BENCH_FULL", "0") == "1"
const NBYTES = FULL ? 4 * 2^20 : 2^18
BenchmarkTools.DEFAULT_PARAMETERS.seconds = FULL ? 5.0 : 1.0

const SUITE = BenchmarkGroup()

# Strategies
# ----------

# The code generation context of each strategy.
# Only this function knows how contexts are made, so it is the one place to adapt for a revision with another API.
function strategy_context(name::String)
    name == "table" && return CodeGenContext(generator=:table)
    name == "goto" && return CodeGenContext(generator=:goto)
    error("unknown strategy $name")
end

const STRATEGIES = ["table", "goto"]

# Inputs
# ------

# The inputs each strategy reads, as name => (bytes -> input).
# The code reads its input through a pointer, so the type that holds the bytes doesn't change it.
# If it reads through a `MemoryRef` instead, which may tell the compiler more about aliasing, benchmark a `String` too.
inputs(strategy) = ["Vector" => identity]

function bench(f, make, bytes)
    data = make(bytes)
    return @benchmarkable $f($data)
end

# Workloads
# ---------

# The data is drawn from a `StableRNG`, so it is the same on every revision and Julia version.

struct Workload
    regex::Automa.RegExp.RE
    data::Vector{UInt8}
    # Actions, or `nothing`, and the code that defines their variables and returns them.
    actions::Union{Nothing, Dict{Symbol, Expr}}
    init::Any
    result::Any
    # The table code doesn't support preconditions.
    table::Bool
end
Workload(regex, data) = Workload(regex, data, nothing, :(), :(nothing), true)

# Long runs of bytes in a state that loops to itself: FASTA records with 60-byte lines.
function fasta_workload()
    rng = StableRNG(1)
    io = IOBuffer()
    i = 0
    while position(io) < NBYTES
        i += 1
        print(io, ">seq", i, "\n")
        for _ in 1:20
            write(io, UInt8[rand(rng, b"ACGT") for _ in 1:60], '\n')
        end
    end
    regex = rep(re">" * re"[a-z0-9]+" * re"\n" * rep1(re"[ACGT]+" * re"\n"))
    return Workload(regex, take!(io))
end

# Short runs: small integers separated by commas and newlines.
function csv_workload()
    rng = StableRNG(2)
    io = IOBuffer()
    while position(io) < NBYTES
        print(io, rand(rng, 0:999), rand(rng, b",,,,\n") |> Char)
    end
    return Workload(rep(re"[0-9]+" * re"[,\n]"), take!(io))
end

# Actions on most bytes: a TSV file whose fields are counted and measured.
function tsv_workload()
    rng = StableRNG(3)
    io = IOBuffer()
    print(io, "name\tposition\tscore\tsequence\n")
    while position(io) < NBYTES
        print(io, "chr", rand(rng, 1:22), '\t', rand(rng, 1:10^6), '\t', rand(rng, 1:100), '\t')
        write(io, UInt8[rand(rng, b"ACGT") for _ in 1:rand(rng, 1:30)], '\n')
    end
    regex = let
        name = onexit!(onenter!(re"[^\t\r\n]+", :mark), :name)
        field = onexit!(onenter!(re"[^\t\r\n]+", :mark), :field)
        nameline = name * rep('\t' * name)
        record = onexit!(field * rep('\t' * field), :record)
        nameline * re"\r?\n" * record * rep(re"\r?\n" * record) * rep(re"\r?\n")
    end
    actions = Dict{Symbol, Expr}(
        :mark => :(mark = p),
        :name => :(nnames += 1),
        :field => :(nfields += 1; width += p - mark),
        :record => :(nrecords += 1),
    )
    init = :(mark = 0; nnames = 0; nfields = 0; width = 0; nrecords = 0)
    return Workload(regex, take!(io), actions, init, :((nnames, nfields, width, nrecords)), true)
end

# Preconditions on every word (goto code only).
function precond_workload()
    rng = StableRNG(4)
    io = IOBuffer()
    while position(io) < NBYTES
        write(io, UInt8[rand(rng, b"abcdefghij") for _ in 1:rand(rng, 1:12)], ' ')
    end
    regex = let
        word = re"[a-z]+"
        precond!(word, :ok)
        rep(word * re" ")
    end
    actions = Dict{Symbol, Expr}(:ok => :(p > 0))
    return Workload(regex, take!(io), actions, :(), :(nothing), false)
end

# The same lines of letters, read through byte sets of four shapes, which time the test of whether a byte is in a set.
const BYTESETS = [
    "range" => (re"([A-z]*\r?\n)*", r"^(?:[A-z]*\r?\n)*$"),
    "ranges" => (re"([A-Za-z]*\r?\n)*", r"^(?:[A-Za-z]*\r?\n)*$"),
    "bytes" => (re"([ACGTacgt]*\r?\n)*", r"^(?:[ACGTacgt]*\r?\n)*$"),
    "mixed" => (re"([A-Za-z\*-]*\r?\n)*", r"^(?:[A-Za-z\*-]*\r?\n)*$"),
]
const BYTESET_DATA = let
    rng = StableRNG(6)
    io = IOBuffer()
    while position(io) < NBYTES
        write(io, UInt8[rand(rng, b"ACGTacgt") for _ in 1:60], '\n')
    end
    take!(io)
end

const WORKLOADS = [
    "fasta" => fasta_workload(),
    "csv" => csv_workload(),
    "tsv_actions" => tsv_workload(),
    "precond" => precond_workload(),
    ("byteset_$name" => Workload(regex, BYTESET_DATA) for (name, (regex, _)) in BYTESETS)...,
]

# Generated functions
# -------------------

const NFUNCS = Ref(0)

# Define a function that runs `workload`'s machine on `data` with `ctx`'s code, and returns the final state and the workload's result.
function define_runner(ctx, machine, w::Workload)
    name = Symbol(:run_, NFUNCS[] += 1)
    return @eval function $(name)(data)
        $(w.init)
        $(generate_init_code(ctx, machine))
        $(generate_exec_code(ctx, machine, w.actions))
        return $(ctx.vars.cs), $(w.result)
    end
end

# Runtime
# -------

SUITE["runtime"] = BenchmarkGroup()
for (wname, w) in WORKLOADS
    group = SUITE["runtime"][wname] = BenchmarkGroup()
    machine = compile(w.regex)
    expected = nothing
    for strategy in STRATEGIES
        strategy == "table" && !w.table && continue
        f = define_runner(strategy_context(strategy), machine, w)
        group[strategy] = BenchmarkGroup()
        for (iname, make) in inputs(strategy)
            # Every strategy and input must agree, and accept the workload.
            # `eval` defined `f` after this loop started, so since Julia 1.12 the loop can only call it through `invokelatest`.
            # The benchmarks run later, so they call it directly.
            result = Base.invokelatest(f, make(w.data))
            expected === nothing && (expected = result)
            result == expected || error("$wname/$strategy/$iname: got $result, expected $expected")
            first(result) == 0 || error("$wname/$strategy/$iname: machine rejected the workload")
            group[strategy][iname] = bench(f, make, w.data)
        end
    end
end

# PCRE, for reference
let w = last(WORKLOADS[1])
    s = String(copy(w.data))
    pcre = r"^(?:>[a-z0-9]+\n(?:[ACGT]+\n)+)*$"
    occursin(pcre, s) || error("PCRE rejected the fasta workload")
    SUITE["runtime"]["fasta"]["pcre"] = @benchmarkable occursin($pcre, $s)
end

let s = String(copy(BYTESET_DATA))
    for (name, (_, pcre)) in BYTESETS
        occursin(pcre, s) || error("PCRE rejected the byteset_$name workload")
        SUITE["runtime"]["byteset_$name"]["pcre"] = @benchmarkable occursin($pcre, $s)
    end
end

# Tokenizer
const TOKENS = [
    re"[A-Za-z_][0-9A-Za-z_]*",
    re"[0-9]+",
    re"\(",
    re"\)",
    re",",
    re"\"[^\"]*\"",
    re"[\t\f ]+",
    re"\n",
]
eval(make_tokenizer(TOKENS; goto=true, version=1))
eval(make_tokenizer(TOKENS; goto=false, version=2))
function count_tokens(data, ::Val{V}) where {V}
    n = 0
    for _ in tokenize(UInt32, data, V)
        n += 1
    end
    return n
end
let
    rng = StableRNG(5)
    words = ["foo", "bar_baz", "x1", "42", "(", ")", ",", "\"a string\"", " ", "  ", "\n"]
    io = IOBuffer()
    while position(io) < NBYTES
        print(io, rand(rng, words))
    end
    s = String(take!(io))
    count_tokens(s, Val(1)) == count_tokens(s, Val(2)) || error("tokenizers disagree")
    group = SUITE["runtime"]["tokenizer"] = BenchmarkGroup()
    group["goto"] = @benchmarkable count_tokens($s, Val(1))
    group["table"] = @benchmarkable count_tokens($s, Val(2))
end

# Streaming readers, over a TranscodingStreams buffer
let w = last(WORKLOADS[1])
    group = SUITE["runtime"]["io_validator"] = BenchmarkGroup()
    for (strategy, goto) in ["goto" => true, "table" => false]
        f = eval(generate_io_validator(Symbol(:io_validate_, strategy), w.regex; goto=goto))
        # As in the runtime loop, `eval` defined `f` after this block started.
        Base.invokelatest(f, NoopStream(IOBuffer(w.data))) === nothing || error("io validator rejected the workload")
        group[strategy] = @benchmarkable $f(io) setup=(io = NoopStream(IOBuffer($(w.data)))) evals=1
    end
end

# Code generation
# ---------------

# Automa's two steps: `compile` makes a machine from regexes, and `generate_code` makes code from a machine.
# Julia compiling that code isn't timed, as it depends on Julia as much as on Automa.
SUITE["codegen"] = BenchmarkGroup()
let w = last(WORKLOADS[3])
    group = SUITE["codegen"]["regex_to_machine"] = BenchmarkGroup()
    group["tsv"] = @benchmarkable compile($(w.regex))
    group["tokenizer"] = @benchmarkable compile($TOKENS)
    machine = compile(w.regex)
    group = SUITE["codegen"]["machine_to_code"] = BenchmarkGroup()
    for strategy in STRATEGIES
        ctx = strategy_context(strategy)
        group[strategy] = @benchmarkable generate_code($ctx, $machine, $(w.actions))
    end
end

# Golden code-generation corpus
# ==============================
#
# A fixed set of machines, actions and contexts whose generated code is recorded in `test/golden/*.txt` by `generate.jl` and compared by `test/codegen_golden.jl`.
# The code is in a canonical form (see `canonical`) that ignores gensym counters, line numbers, block nesting and how Julia prints an `Expr`, so a refactor that keeps every snapshot generates the same code.

module GoldenCorpus

using Automa

const STRATEGIES = [
    "table" => () -> CodeGenContext(generator=:table),
    "goto" => () -> CodeGenContext(generator=:goto),
]

has_precond(machine) = any(
    !isempty(e.precond) for s in Automa.traverse(machine.start) for (e, _) in s.edges
)

logging_actions(machine) = Dict{Symbol,Expr}(
    a => :(push!(logger, $(QuoteNode(a)))) for a in Automa.machine_names(machine)
)

const MACHINES = [
    "fasta" => let
        header = onexit!(onenter!(re"[a-z]+", :enter_header), :exit_header)
        seq = onexit!(re"[ACGT]+", :seq)
        record = onexit!(re">" * header * re"\n" * rep1(seq * re"\n"), :record)
        rep(record)
    end,
    "all_final" => onall!(rep(re"a" | re"bc"), :all) * onfinal!(opt(re"d"), :final),
    "numbers" => rep(onenter!(re"[0-9]+", :number) * re"," * rep(re" ")),
    "precond" => let
        r = re"[a-z]+"
        precond!(r, :ok)
        rep(r * re" ")
    end,
    "tsv" => let
        name = onexit!(onenter!(re"[^\t\r\n]+", :mark), :name)
        field = onexit!(onenter!(re"[^\t\r\n]+", :mark), :field)
        nameline = name * rep('\t' * name)
        record = onexit!(field * rep('\t' * field), :record)
        nameline * re"\r?\n" * record * rep(re"\r?\n" * record) * rep(re"\r?\n")
    end,
    "unicode" => rep1(re"αβ" | re"[0-9]+"),
]

# Actions with pseudomacros, to snapshot their expansion.
const ESCAPE = let
    machine = compile(rep(onexit!(re"[a-z]+", :word) * re" "))
    actions = Dict{Symbol,Expr}(:word => quote
        nwords += 1
        nwords == 2 && @escape
    end)
    (machine, actions)
end

const TOKENS = [re"[A-Za-z_][0-9A-Za-z_!]*!", re"\(", re"\)", re",", re"abc", re"\"", re"[\t\f ]+"]

"""
    snapshots()::Vector{Pair{String,Any}}

The named code of the corpus, as `name => Expr`.
"""
function snapshots()
    out = Pair{String,Any}[]
    for (mname, regex) in MACHINES
        machine = compile(regex)
        actions = logging_actions(machine)
        if has_precond(machine)
            actions[:ok] = Expr(:block, true)
        end
        for (sname, ctx) in STRATEGIES
            sname == "table" && has_precond(machine) && continue
            push!(out, "$(mname)_$(sname)" => generate_code(ctx(), machine, actions))
        end
    end
    for (sname, ctx) in STRATEGIES
        machine, actions = ESCAPE
        push!(out, "escape_$(sname)" => generate_code(ctx(), machine, actions))
    end
    regex = last(MACHINES[findfirst(p -> first(p) == "tsv", MACHINES)])
    push!(out, "validator_table" => generate_buffer_validator(:v, regex; goto=false))
    push!(out, "validator_goto" => generate_buffer_validator(:v, regex; goto=true))
    push!(out, "io_validator_table" => generate_io_validator(:v, regex; goto=false))
    push!(out, "io_validator_goto" => generate_io_validator(:v, regex; goto=true))
    push!(out, "tokenizer_table" => make_tokenizer(TOKENS; goto=false))
    push!(out, "tokenizer_goto" => make_tokenizer(TOKENS; goto=true))
    let (machine, actions) = ESCAPE
        actions = merge(actions, Dict{Symbol,Expr}(:word => quote
            @mark
            n = @relpos(p)
            m = @abspos(n)
            nwords += 1
        end))
        for (sname, ctx) in STRATEGIES[1:2]
            push!(out, "reader_$(sname)" => generate_reader(
                :r, machine; context=ctx(), actions=actions,
                initcode=:(nwords = 0), loopcode=:(@setbuffer), returncode=:(return @markpos),
            ))
        end
    end
    return out
end

# Canonical form
# --------------

# A checksum of an array's contents that doesn't depend on Julia's `hash`.
function checksum(a::AbstractArray)
    h = UInt64(14695981039346656037)
    for x in a
        h = (h ⊻ (Int64(x) % UInt64)) * UInt64(1099511628211)
    end
    return h
end

isgensym(s::Symbol) = startswith(String(s), "##")

function canonical(ex)
    buf = IOBuffer()
    # Print types as seen from Automa, whichever module calls this.
    io = IOContext(buf, :module => Automa)
    names = Dict{Symbol,String}()
    canonical!(io, ex, names, 0)
    return String(take!(buf))
end

# Splice nested blocks into their parent block, and drop line numbers.
function flatargs(ex::Expr)
    args = Any[]
    for a in ex.args
        a isa LineNumberNode && continue
        if ex.head === :block && a isa Expr && a.head === :block
            append!(args, flatargs(a))
        else
            push!(args, a)
        end
    end
    return args
end

function canonical!(io, x, names, depth)
    pad = "  "^depth
    if x isa Expr
        args = flatargs(x)
        if all(a -> !(a isa Expr), args) && length(args) ≤ 4
            print(io, pad, "(", x.head)
            for a in args
                print(io, " ")
                canonical!(io, a, names, 0)
            end
            print(io, ")\n")
        else
            print(io, pad, "(", x.head, "\n")
            for a in args
                if a isa Expr
                    canonical!(io, a, names, depth + 1)
                else
                    print(io, pad, "  ")
                    canonical!(io, a, names, 0)
                    print(io, "\n")
                end
            end
            print(io, pad, ")\n")
        end
    elseif x isa Symbol
        print(io, isgensym(x) ? get!(() -> "#g$(length(names) + 1)", names, x) : repr(x))
    elseif x isa QuoteNode
        print(io, "(quote ")
        canonical!(io, x.value, names, 0)
        print(io, ")")
    elseif x isa GlobalRef
        print(io, "GlobalRef(", x.mod, ".", x.name, ")")
    elseif x isa LineNumberNode
        print(io, "#ln")
    elseif x isa AbstractString
        print(io, repr(String(x)))
    elseif x isa Union{Bool,Nothing}
        print(io, x)
    elseif x isa Number
        print(io, typeof(x), "(", x, ")")
    elseif x isa AbstractRange
        print(io, typeof(x), "(", first(x), ":", last(x), ")")
    elseif x isa AbstractArray
        print(io, typeof(x), size(x), "#", string(checksum(x); base=16))
    elseif x isa Automa.Machine
        print(io, "Machine(n_states=", x.n_states, ")")
    elseif x isa Function
        print(io, "fn:", nameof(x))
    elseif x isa UnionAll
        # Julia 1.6 prints a type alias by its definition, so look up its name.
        m = parentmodule(Base.unwrap_unionall(x).name.wrapper)
        defined = Base.names(m; all=true)
        i = findfirst(s -> !startswith(string(s), '#') && isdefined(m, s) && getfield(m, s) === x, defined)
        print(io, "type:", i === nothing ? x : defined[i])
    elseif x isa Type
        print(io, "type:", x)
    else
        print(io, "obj:", typeof(x))
    end
end

end # module

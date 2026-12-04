## [Unreleased]
* Add a benchmark suite of every code generation strategy (`benchmark/benchmarks.jl`)
* Add a benchmark runner (`benchmark/run.jl`) that compares git revisions
* Benchmark each pull request against its base in CI, or any two revisions by hand
* Add golden snapshots of the generated code (`test/golden`)
* Generate the same code on every Julia version

## [1.2.0]
* Add `Base.copy(::RE)` to more easily generate multiple regex with different
  actions
* Remove the SIMD.jl dependency without loss of performance
* Reduce boxing and improve type inference in codegen

## [1.1.0]
* Re-enable SIMD for goto CodeGenContext

## [1.0.4]
* Bump TranscodingStreams to version 0.11

## [1.0.3]
* Fix a bug when displaying Automa machine errors when the user has not imported
  the symbol Automa

## [1.0.2]
* Bump documenter to version 1.0
* Bump TranscodingStreams to version 0.10

## [1.0.1]
* Do not assert buffer mark has been set in special macros
* Seveal bugfixes and documentation improvements to Tokenizer

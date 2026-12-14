# bilevel.jl: the bilevel NBS written as an MCP (KKT of max W plus the split row), solved with PATH.
# Run from the repo root:  julia --project=mcp_julia mcp_julia/src/bilevel.jl
# or in the REPL:          include("mcp_julia/src/bilevel.jl")
using JuMP, PATHSolver
include(joinpath(@__DIR__, "toy_data.jl"))
println("bilevel.jl runs")
